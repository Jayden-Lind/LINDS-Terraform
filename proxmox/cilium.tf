# Cilium is the only dataplane: kube-proxy is off in the Talos config. The
# nodes reach the API server through KubePrism on localhost:7445.

locals {
  cilium_version = "1.20.5"

  # BGP: each site peers with its router. Cilium advertises the PodCIDRs, the
  # LoadBalancer addresses and the ClusterIPs, so the LAN reaches each Service.
  bgp = {
    jd = {
      local_asn    = 64512
      peer_asn     = 64550
      peer_address = "10.0.53.1"
    }
    linds = {
      local_asn    = 64513
      peer_asn     = 64551
      peer_address = "10.3.1.1"
    }
  }

  lb_pool_cidr = "172.16.1.0/24"

  # Cilium 1.20 serves these resources under cilium.io/v2.
  cilium_cr_api_version = "cilium.io/v2"

  cilium_values = {
    ipam = {
      mode = "kubernetes"
    }
    # Restart the agents when their ConfigMap changes.
    rollOutCiliumPods    = true
    kubeProxyReplacement = true
    # Translate a Service address once, at connect(), in each pod.
    #
    # NOTE: If a node dies, the TCP clients of its pods wait for their own
    # timeouts.
    #
    # CAUTION: gatewayAPI.enabled sets hostNamespaceOnly to true. Keep both off.
    socketLB = {
      enabled           = true
      hostNamespaceOnly = false
    }
    # Use Service.spec.trafficDistribution, so that a pod uses the endpoints of
    # its own site. It needs the node label topology.kubernetes.io/zone (talos.tf).
    #
    # snat: with DSR, a reply between the sites does not go the same way as the
    # request, and a router firewall can drop it.
    #
    # disabled: an XDP program on virtio-net turns off the receive offloads of
    # the guest.
    loadBalancer = {
      serviceTopology = true
      mode            = "snat"
      acceleration    = "disabled"
    }
    pmtuDiscovery = {
      enabled = true
    }
    bandwidthManager = {
      enabled = true
      bbr     = true
    }
    k8sServiceHost = "localhost"
    k8sServicePort = 7445
    securityContext = {
      capabilities = {
        ciliumAgent      = ["CHOWN", "KILL", "NET_ADMIN", "NET_RAW", "IPC_LOCK", "SYS_ADMIN", "SYS_RESOURCE", "DAC_OVERRIDE", "FOWNER", "SETGID", "SETUID"]
        cleanCiliumState = ["NET_ADMIN", "SYS_ADMIN", "SYS_RESOURCE"]
      }
    }
    cgroup = {
      autoMount = {
        enabled = false
      }
      hostRoot = "/sys/fs/cgroup"
    }
    # No gatewayAPI block: nothing uses Gateway API, and it makes the datapath
    # slower. To use it, install its CRDs first.
    #
    # CAUTION: The L7 proxy is off. A policy with `toFQDNs`, `rules.dns` or
    # `rules.http` does nothing while this is false.
    l7Proxy = false
    bgpControlPlane = {
      enabled = true
    }
    envoy = {
      enabled = false
    }
    # Native routing: BGP advertises the PodCIDRs to the routers, so no
    # encapsulation is necessary.
    routingMode           = "native"
    ipv4NativeRoutingCIDR = "10.244.0.0/16"
    autoDirectNodeRoutes  = true
    # The nodes are on two L2 segments. Use the default gateway for the other
    # site.
    directRoutingSkipUnreachable = true
    bpf = {
      masquerade = true
      # A conntrack and NAT map for each CPU has no shared lock, but each CPU gets
      # only its part of the map. So the map size is two times the default.
      distributedLRU = {
        enabled = true
      }
      mapDynamicSizeRatio = 0.005
      enableTCX           = true
      lbExternalClusterIP = true
      # datapathMode stays at the default, veth. A test with netkit showed no gain
      # on these virtio nodes.
    }
    # BIG TCP needs a NIC that sends GSO packets larger than 64 KiB. virtio-net
    # does not.
    enableIPv4BIGTCP     = false
    enableIPv4Masquerade = true
    endpointRoutes = {
      enabled = false
    }

    conntrackGCInterval = "0s"

    wellKnownIdentities = {
      enabled = true
    }

    bpfClockProbe = true

    # interval: 60s as the other scrape jobs, not the chart default of 10s. This
    # applies to the operator and the Hubble monitors below also.
    prometheus = {
      enabled = true
      serviceMonitor = {
        enabled  = true
        interval = "60s"
      }
    }

    operator = {
      # Renew the leader lease each 15 s, not each 2 s: fewer writes to etcd.
      # A leader that dies is replaced after up to 60 s.
      extraArgs = [
        "--leader-election-lease-duration=60s",
        "--leader-election-renew-deadline=40s",
        "--leader-election-retry-period=15s",
      ]
      prometheus = {
        enabled = true
        serviceMonitor = {
          enabled  = true
          interval = "60s"
        }
      }
    }

    hubble = {
      enabled = true
      metrics = {
        enableOpenMetrics = true
        # No httpV2 (it needs the L7 proxy) and no port-distribution (too many
        # series). The Hubble UI works with these five.
        enabled = ["dns", "drop", "tcp", "flow", "icmp"]
        serviceMonitor = {
          enabled  = true
          interval = "60s"
        }
      }
      relay = {
        enabled = true
      }
      ui = {
        enabled = true
        ingress = {
          enabled   = true
          className = "nginx"
          annotations = {
            "cert-manager.io/cluster-issuer" = "linds-ca"
            # Kyverno adds these annotations to each other Ingress, but not in
            # kube-system. Keep the values the same as the Kyverno policy
            # ingress-cert-server-auth in LINDS-Kubernetes.
            "cert-manager.io/usages"                = "digital signature, key encipherment, server auth"
            "cert-manager.io/duration"              = "2160h"
            "cert-manager.io/private-key-algorithm" = "ECDSA"
            "cert-manager.io/private-key-size"      = "384"
          }
          hosts = ["hubble.linds.com.au"]
          tls = [
            {
              secretName = "hubble-linds-tls"
              hosts      = ["hubble.linds.com.au"]
            }
          ]
        }
      }
    }
  }

  # The Cilium BGP resources. kubectl applies them: the kubernetes_manifest
  # resource needs the CRDs at plan time, before the Cilium release exists.
  cilium_bgp_manifests = concat(
    [
      {
        apiVersion = local.cilium_cr_api_version
        kind       = "CiliumBGPPeerConfig"
        metadata   = { name = "cilium-peer-config" }
        spec = {
          ebgpMultihop = 1
          timers = {
            holdTimeSeconds         = 90
            keepAliveTimeSeconds    = 30
            connectRetryTimeSeconds = 120
          }
          gracefulRestart = {
            enabled            = true
            restartTimeSeconds = 120
          }
          families = [
            {
              afi  = "ipv4"
              safi = "unicast"
              advertisements = {
                matchLabels = { advertise = "bgp" }
              }
            }
          ]
        }
      }
    ],
    [
      for site in sort(keys(local.bgp)) : {
        apiVersion = local.cilium_cr_api_version
        kind       = "CiliumBGPClusterConfig"
        metadata   = { name = "cilium-bgp-${site}" }
        spec = {
          nodeSelector = {
            matchLabels = { datacenter = site }
          }
          bgpInstances = [
            {
              name     = "${site}-instance"
              localASN = local.bgp[site].local_asn
              peers = [
                {
                  name        = "${site}-vyos-01-peer"
                  peerASN     = local.bgp[site].peer_asn
                  peerAddress = local.bgp[site].peer_address
                  peerConfigRef = {
                    name = "cilium-peer-config"
                  }
                }
              ]
            }
          ]
        }
      }
    ],
  )

  cilium_lb_manifests = [
    {
      apiVersion = local.cilium_cr_api_version
      kind       = "CiliumLoadBalancerIPPool"
      metadata = {
        name   = "lb-pool"
        labels = { pool = "lb" }
      }
      spec = {
        blocks = [{ cidr = local.lb_pool_cidr }]
      }
    },
    {
      apiVersion = local.cilium_cr_api_version
      kind       = "CiliumBGPAdvertisement"
      metadata = {
        name   = "bgp-advertisements-service"
        labels = { advertise = "bgp" }
      }
      spec = {
        advertisements = [
          {
            advertisementType = "Service"
            service = {
              # Each node advertises each ClusterIP as a /32, so the router has an ECMP set.
              # CAUTION: This needs bpf.lbExternalClusterIP = true. Without it, a node drops
              # the traffic to a ClusterIP.
              addresses = ["LoadBalancerIP", "ExternalIP", "ClusterIP"]
            }
            # Match every service.
            selector = {
              matchExpressions = [
                {
                  key      = "somekey"
                  operator = "NotIn"
                  values   = ["never-match-this"]
                }
              ]
            }
          }
        ]
      }
    },
    {
      apiVersion = local.cilium_cr_api_version
      kind       = "CiliumBGPAdvertisement"
      metadata = {
        name   = "bgp-advertisements-podcidr"
        labels = { advertise = "bgp" }
      }
      spec = {
        advertisements = [{ advertisementType = "PodCIDR" }]
      }
    },
    # NOTE: The Service advertisement above covers the LoadBalancer addresses.
    # The CRD has no advertisement type for a CiliumLoadBalancerIPPool.
  ]

  cilium_bgp_yaml = join("\n---\n", [
    for m in concat(local.cilium_bgp_manifests, local.cilium_lb_manifests) : yamlencode(m)
  ])
}

resource "helm_release" "cilium" {
  name       = "cilium"
  repository = "https://helm.cilium.io/"
  chart      = "cilium"
  namespace  = "kube-system"
  version    = local.cilium_version

  # The agents restart two at a time on seven nodes. The default of 300 s is
  # too short.
  timeout = 900

  values = [yamlencode(local.cilium_values)]

  depends_on = [talos_cluster_kubeconfig.this]
}

resource "null_resource" "cilium_bgp_config" {
  # A hash of the rendered manifests: a change to a resource applies it again.
  triggers = {
    manifests = sha256(local.cilium_bgp_yaml)
  }

  provisioner "local-exec" {
    interpreter = ["/bin/bash", "-c"]

    # The manifests go through the environment, not a heredoc: the indentation
    # of a heredoc breaks the YAML.
    environment = {
      KUBECONFIG    = local_file.kubeconfig.filename
      BGP_MANIFESTS = local.cilium_bgp_yaml
    }

    command = <<-EOT
      set -euo pipefail

      echo "Waiting for Cilium BGP CRDs..."
      until kubectl get crd ciliumbgpclusterconfigs.cilium.io >/dev/null 2>&1; do
        sleep 5
      done

      printf '%s\n' "$BGP_MANIFESTS" | kubectl apply -f -
    EOT
  }

  depends_on = [
    helm_release.cilium,
    local_file.kubeconfig,
  ]
}
