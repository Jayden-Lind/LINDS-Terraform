# The Talos cluster: one control plane node and four workers at JD, and two
# workers at LINDS. Each node has a static address, a hostname and resolvers.
#
# NOTE: Keep the Kea reservations on the routers. A node in maintenance mode
# gets its address from them.

locals {
  # To upgrade: change talos_version and merge. deploy/linds-tf-deploy applies
  # the machine configs, then upgrades the nodes one at a time.
  #
  # CAUTION: Change kubernetes_version to a new minor only after all nodes run
  # a Talos that supports it. A patch release can go with a Talos change.
  # Talos 1.14 refuses Kubernetes 1.38 ("too new to be used with Talos"), so
  # renovate.json5 offers no minor above 1.37. Change that limit together
  # with the Talos minor.
  talos_version      = "v1.14.8"
  kubernetes_version = "v1.37.4"

  # The version of the machine config format. It is not the installed Talos
  # version, and it does not follow talos_version.
  #
  # From v1.14, the config is one document for each feature. Talos rejects a
  # config that sets one thing in two places, so each patch below is a document
  # of the new type.
  #
  # CAUTION: Before you raise the contract, render the config with the new
  # value and compare it with the old render. Then apply it to one worker with
  # `talosctl apply-config --mode=try`.
  talos_config_contract = "v1.14"

  cluster_name     = "talos-cluster"
  cluster_endpoint = "https://10.0.53.200:6443"

  controlplane_node = "10.0.53.200"
  worker_nodes_jd   = [for i in range(4) : "10.0.53.${201 + i}"]
  worker_nodes_lind = [for i in range(2) : "10.3.1.${100 + i}"]

  # The network values of each site.
  # schematic: the key of the image factory schematic (talos-schematic.tf).
  # ntp: the site router is first, so the nodes of a site keep the same time
  # when the WAN is down.
  talos_sites = {
    jd = {
      subnet      = "10.0.53.0/24"
      gateway     = "10.0.53.1"
      nameservers = ["10.0.53.1"]
      ntp         = ["10.0.53.1", "time.cloudflare.com", "pool.ntp.org"]
      schematic   = "amd"
    }
    linds = {
      subnet      = "10.3.1.0/24"
      gateway     = "10.3.1.1"
      nameservers = ["10.3.1.1", "10.3.1.200"]
      ntp         = ["10.3.1.1", "time.cloudflare.com", "pool.ntp.org"]
      schematic   = "intel"
    }
  }

  # Node address => hostname and site. The hostname is the Kubernetes node name.
  # WARNING: Never change a hostname. The kubelet would register a second Node,
  # and the pods, volumes and labels of the old one would not follow.
  talos_nodes = merge(
    { (local.controlplane_node) = { hostname = "talos-cp", site = "jd" } },
    { for i, ip in local.worker_nodes_jd : ip => { hostname = format("talos-worker-%02d", i + 1), site = "jd" } },
    { for i, ip in local.worker_nodes_lind : ip => { hostname = format("talos-linds-worker-%02d", i + 1), site = "linds" } },
  )

  # The documents that differ between nodes or sites.
  #
  # LinkConfig: `ens18` is the one NIC of each VM. The document also stops DHCP.
  # A route with no destination is the default route.
  #
  # KubeNodeConfig: the kubelet takes its node IP from the node subnet only.
  # topology.kubernetes.io/zone is for topology-aware routing. `datacenter` is
  # for the nodeSelectors and spread constraints in LINDS-Kubernetes.
  #
  # HostnameConfig: `auto: off` is necessary. Talos rejects a config that has
  # `auto` and `hostname`.
  #
  # UnattendedInstallConfig: the installer image for `talosctl upgrade` and for
  # a first install.
  talos_node_docs = {
    for ip, node in local.talos_nodes : ip => [
      {
        apiVersion = "v1alpha1"
        kind       = "LinkConfig"
        name       = "ens18"
        addresses = [
          { address = "${ip}/${split("/", local.talos_sites[node.site].subnet)[1]}" },
        ]
        routes = [
          {
            gateway = local.talos_sites[node.site].gateway
            metric  = 1024
          },
        ]
      },
      {
        apiVersion  = "v1alpha1"
        kind        = "ResolverConfig"
        nameservers = [for address in local.talos_sites[node.site].nameservers : { address = address }]
        searchDomains = {
          domains = ["linds.com.au"]
        }
      },
      {
        apiVersion = "v1alpha1"
        kind       = "TimeSyncConfig"
        ntp = {
          servers = local.talos_sites[node.site].ntp
        }
      },
      {
        apiVersion = "v1alpha1"
        kind       = "KubeNodeConfig"
        nodeIP = {
          validSubnets = [local.talos_sites[node.site].subnet]
        }
        labels = {
          datacenter                    = node.site
          "topology.kubernetes.io/zone" = node.site
        }
      },
      {
        apiVersion = "v1alpha1"
        kind       = "HostnameConfig"
        auto       = "off"
        hostname   = "${node.hostname}.linds.com.au"
      },
      {
        apiVersion = "v1alpha1"
        kind       = "UnattendedInstallConfig"
        installer = {
          image = "factory.talos.dev/installer/${talos_image_factory_schematic.this[local.talos_sites[node.site].schematic].id}:${local.talos_version}"
        }
        provisioning = {
          diskSelector = {
            match = "disk.dev_path == \"/dev/sda\""
          }
          wipe = false
        }
      },
    ]
  }

  # The documents that every node gets.
  talos_common_docs = [
    {
      apiVersion = "v1alpha1"
      kind       = "KubeletConfig"
      # The slim kubelet image. Each iSCSI and SMB volume is a CSI volume, and the
      # slim image has nfs-common for the NFS volumes.
      image = "ghcr.io/siderolabs/kubelet:${local.kubernetes_version}"
      # `config` is the KubeletConfiguration (the old machine.kubelet.extraConfig).
      config = {
        # Pull images in parallel.
        serializeImagePulls   = false
        maxParallelImagePulls = 5

        # The Talos services use more than the default of 512Mi.
        # A map in `config` replaces the default map, so the other three values are
        # the Talos defaults again.
        systemReserved = {
          cpu                 = "50m"
          memory              = "1536Mi"
          "ephemeral-storage" = "256Mi"
          pid                 = "100"
        }
        # Evict pods before the kernel OOM killer starts: it does not choose by
        # pod priority. The four disk values are the kubelet defaults.
        evictionHard = {
          "memory.available"   = "500Mi"
          "nodefs.available"   = "10%"
          "nodefs.inodesFree"  = "5%"
          "imagefs.available"  = "15%"
          "imagefs.inodesFree" = "5%"
        }
        # Without a limit, one pod can use all PIDs of the node.
        podPidsLimit = 4096
      }
    },
    {
      apiVersion = "v1alpha1"
      kind       = "ResolverConfig"
      hostDNS = {
        enabled = true
        # CoreDNS forwards to the upstream DNS servers itself (LINDS-Kubernetes).
        # The hostDNS hop dropped queries with the socket load balancer of Cilium.
        forwardKubeDNSToHost = false
      }
    },
    {
      apiVersion = "v1alpha1"
      kind       = "KubePrismConfig"
      port       = 7445
    },
    {
      apiVersion = "v1alpha1"
      kind       = "SysctlConfig"
      params = {
        # fq, as the bandwidth manager of Cilium needs. Cilium also sets it.
        "net.core.default_qdisc" = "fq"
        # 1 hardens the BPF JIT for unprivileged loaders only. With the Talos
        # default of 2, the datapath of Cilium is slower. Talos logs "overriding
        # KSPP enforced parameter" at boot for this line.
        "net.core.bpf_jit_harden" = "1"

        # NOTE: Do not set net.ipv4.tcp_rmem. The default of the kernel is larger.
        "net.core.somaxconn"              = "65535"
        "net.core.netdev_max_backlog"     = "65535"
        "net.core.rmem_max"               = "16777216"
        "net.core.wmem_max"               = "16777216"
        "net.core.busy_poll"              = "50"
        "net.core.busy_read"              = "50"
        "net.ipv4.tcp_wmem"               = "4096 65536 16777216"
        "net.ipv4.tcp_max_syn_backlog"    = "65535"
        "net.ipv4.tcp_tw_reuse"           = "1"
        "net.ipv4.ip_local_port_range"    = "10240 65535"
        "net.ipv4.tcp_fin_timeout"        = "15"
        "net.ipv4.tcp_keepalive_time"     = "600"
        "net.ipv4.tcp_keepalive_intvl"    = "30"
        "net.ipv4.tcp_keepalive_probes"   = "10"
        "net.ipv4.tcp_congestion_control" = "bbr"
        "net.ipv4.tcp_fastopen"           = "3"
        "net.netfilter.nf_conntrack_max"  = "1048576"
        "fs.inotify.max_user_watches"     = "1048576"
        "fs.inotify.max_user_instances"   = "8192"
        "fs.file-max"                     = "2097152"
        "vm.max_map_count"                = "262144"
        "vm.compaction_proactiveness"     = "0"
        "vm.zone_reclaim_mode"            = "0"
        "vm.page_lock_unfairness"         = "1"
      }
    },
    # No discovery service: there is one cluster and no KubeSpan. Discovery is
    # off only when the document is absent, so the patch deletes it.
    {
      apiVersion = "v1alpha1"
      kind       = "DiscoveryServiceConfig"
      name       = "default"
      "$patch"   = "delete"
    },
    # CAUTION: The base config has `true` for the next two documents. Each one
    # is a change to test on one worker first:
    # - mount.secure adds nosuid and nodev to /var.
    # - workloadIsolation moves containerd and the kubelet into other namespaces.
    {
      apiVersion = "v1alpha1"
      kind       = "VolumeConfig"
      name       = "EPHEMERAL"
      mount = {
        secure = false
      }
    },
    {
      apiVersion        = "v1alpha1"
      kind              = "SecurityProfileConfig"
      workloadIsolation = false
    },
    # Trim the filesystems of Talos each week. The disk of each node is thin, and
    # /var has no `discard` mount option.
    {
      apiVersion = "v1alpha1"
      kind       = "FilesystemTrimConfig"
      interval   = "168h0m0s"
    },
    # Read ahead 16 MiB on NFS mounts: a sequential read is about four times as
    # fast. The name 0:* in the class bdi matches NFS mounts only.
    # Talos v1.14 has no document for udev rules, so this patch is in the old
    # `machine:` document.
    {
      machine = {
        udev = {
          rules = [
            "SUBSYSTEM==\"bdi\", KERNEL==\"0:*\", ACTION==\"add|change\", ATTR{read_ahead_kb}=\"16384\"",
          ]
        }
      }
    },
  ]

  # The documents that only the control plane gets.
  talos_cp_docs = [
    # A soft taint: the scheduler puts a pod on the control plane only when no
    # worker can take it. This node is also etcd and the API server.
    # A patch adds to the labels and replaces the value of the taint. The value
    # before the colon is empty; PreferNoSchedule is the effect.
    {
      apiVersion = "v1alpha1"
      kind       = "KubeNodeConfig"
      taints = {
        "node-role.kubernetes.io/control-plane" = ":PreferNoSchedule"
      }
    },
    # No leader election: there is one controller-manager and one scheduler, and
    # the lease renewals were most of the writes to etcd.
    #
    # WARNING: Set both to "true" BEFORE you add a second control plane node.
    # If not, two controller-managers act on the cluster at the same time.
    {
      apiVersion = "v1alpha1"
      kind       = "KubeControllerManagerConfig"
      extraArgs = {
        "leader-elect" = "false"
      }
    },
    {
      apiVersion = "v1alpha1"
      kind       = "KubeSchedulerConfig"
      extraArgs = {
        "leader-elect" = "false"
      }
    },
    # etcd commits its database each second, not each 100 ms. That is fewer disk
    # writes, and no write is less durable: the WAL has each entry.
    # Talos v1.14 has no document for etcd, so this patch is in the old
    # `cluster:` document.
    {
      cluster = {
        etcd = {
          extraArgs = {
            "backend-batch-interval" = "1s"
          }
        }
      }
    },
    # Cilium is the CNI and replaces kube-proxy. cilium.tf installs it. Flannel
    # is off only when its document is absent.
    {
      apiVersion = "v1alpha1"
      kind       = "KubeFlannelCNIConfig"
      "$patch"   = "delete"
    },
    {
      apiVersion = "v1alpha1"
      kind       = "KubeProxyConfig"
      enabled    = false
    },
    # Audit each change to the cluster, not each request. The first rule that
    # matches wins. To audit reads of a resource, put a Metadata rule for it
    # above the get/list/watch rule.
    {
      apiVersion = "v1alpha1"
      kind       = "KubeAuditPolicyConfig"
      configuration = {
        apiVersion = "audit.k8s.io/v1"
        kind       = "Policy"
        omitStages = ["RequestReceived"]
        rules = [
          {
            level = "None"
            resources = [
              { group = "coordination.k8s.io", resources = ["leases"] },
            ]
          },
          {
            level = "None"
            verbs = ["get", "list", "watch"]
          },
          # Events are a log already. Reviews change nothing.
          {
            level = "None"
            resources = [
              { group = "", resources = ["events"] },
              { group = "events.k8s.io", resources = ["events"] },
              { group = "authentication.k8s.io", resources = ["tokenreviews"] },
              {
                group = "authorization.k8s.io"
                resources = [
                  "subjectaccessreviews",
                  "selfsubjectaccessreviews",
                  "selfsubjectrulesreviews",
                  "localsubjectaccessreviews",
                ]
              },
            ]
          },
          {
            level = "Metadata"
          },
        ]
      }
    },
    {
      apiVersion = "v1alpha1"
      kind       = "KubeAdmissionControlConfig"
      name       = "PodSecurity"
      configuration = {
        apiVersion = "pod-security.admission.config.k8s.io/v1"
        # Enforce nothing: the CSI drivers, Cilium and Home Assistant need
        # privileged pods. Warn and audit at baseline.
        defaults = {
          audit             = "baseline"
          "audit-version"   = "latest"
          enforce           = "privileged"
          "enforce-version" = "latest"
          warn              = "baseline"
          "warn-version"    = "latest"
        }
        # NOTE: A patch cannot remove list entries. The base config exempts
        # kube-system, and that exemption stays.
        exemptions = {
          namespaces     = []
          runtimeClasses = []
          usernames      = []
        }
        kind = "PodSecurityConfiguration"
      }
    },
    # No anonymous requests to the API server, and no startup probe.
    #
    # WARNING: Do not set startupProbes to true while anonymous access is off.
    # The probe reads /livez without a credential, so the kubelet would restart
    # the API server.
    {
      apiVersion = "v1alpha1"
      kind       = "KubeAuthenticationConfig"
      configuration = {
        anonymous = {
          enabled = false
        }
      }
    },
    {
      apiVersion    = "v1alpha1"
      kind          = "KubeAPIServerConfig"
      startupProbes = false
    },
  ]

  # The patch lists. Each document is one patch.
  talos_cp_patches = [
    for doc in concat(local.talos_common_docs, local.talos_node_docs[local.controlplane_node], local.talos_cp_docs) : yamlencode(doc)
  ]
  talos_worker_patches = {
    for ip in concat(local.worker_nodes_jd, local.worker_nodes_lind) : ip => [
      for doc in concat(local.talos_common_docs, local.talos_node_docs[ip]) : yamlencode(doc)
    ]
  }
}

resource "talos_machine_secrets" "this" {
}

# kubernetes_version sets the images of the control plane static pods. Without
# it, the provider uses the version that it was built with.
data "talos_machine_configuration" "controlplane" {
  cluster_name       = local.cluster_name
  cluster_endpoint   = local.cluster_endpoint
  machine_type       = "controlplane"
  machine_secrets    = talos_machine_secrets.this.machine_secrets
  kubernetes_version = local.kubernetes_version
  talos_version      = local.talos_config_contract
}

data "talos_machine_configuration" "worker" {
  cluster_name       = local.cluster_name
  cluster_endpoint   = local.cluster_endpoint
  machine_type       = "worker"
  machine_secrets    = talos_machine_secrets.this.machine_secrets
  kubernetes_version = local.kubernetes_version
  talos_version      = local.talos_config_contract
}

data "talos_client_configuration" "this" {
  cluster_name         = local.cluster_name
  client_configuration = talos_machine_secrets.this.client_configuration

  endpoints = [local.controlplane_node]

  nodes = concat(
    [local.controlplane_node],
    local.worker_nodes_jd,
    local.worker_nodes_lind,
  )
}

# apply_mode = no_reboot: a change that needs a reboot fails. With the default
# "auto", an apply would reboot all nodes at the same time.
resource "talos_machine_configuration_apply" "controlplane" {
  client_configuration        = talos_machine_secrets.this.client_configuration
  machine_configuration_input = data.talos_machine_configuration.controlplane.machine_configuration
  node                        = local.controlplane_node
  apply_mode                  = "no_reboot"

  config_patches = local.talos_cp_patches

  depends_on = [module.talos_cp_jd]
}

resource "talos_machine_configuration_apply" "worker" {
  count = length(local.worker_nodes_jd)

  client_configuration        = talos_machine_secrets.this.client_configuration
  machine_configuration_input = data.talos_machine_configuration.worker.machine_configuration
  node                        = local.worker_nodes_jd[count.index]
  apply_mode                  = "no_reboot"

  config_patches = local.talos_worker_patches[local.worker_nodes_jd[count.index]]

  depends_on = [module.talos_workers_jd]
}

resource "talos_machine_configuration_apply" "worker_linds" {
  count = length(local.worker_nodes_lind)

  client_configuration        = talos_machine_secrets.this.client_configuration
  machine_configuration_input = data.talos_machine_configuration.worker.machine_configuration
  node                        = local.worker_nodes_lind[count.index]
  apply_mode                  = "no_reboot"

  config_patches = local.talos_worker_patches[local.worker_nodes_lind[count.index]]

  depends_on = [module.talos_workers_linds]
}

resource "talos_machine_bootstrap" "this" {
  client_configuration = talos_machine_secrets.this.client_configuration
  node                 = local.controlplane_node

  depends_on = [talos_machine_configuration_apply.controlplane]
}

resource "talos_cluster_kubeconfig" "this" {
  client_configuration = talos_machine_secrets.this.client_configuration
  node                 = local.controlplane_node

  depends_on = [talos_machine_bootstrap.this]
}

resource "local_file" "talosconfig" {
  filename        = "${path.module}/talosconfig"
  content         = data.talos_client_configuration.this.talos_config
  file_permission = "0600"
}

resource "local_file" "kubeconfig" {
  filename        = "${path.module}/kubeconfig"
  content         = talos_cluster_kubeconfig.this.kubeconfig_raw
  file_permission = "0600"
}
