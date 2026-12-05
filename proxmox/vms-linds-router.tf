# LINDS-Router-01 (114): the LINDS router, Debian 13. The same build as
# JD-Router-01 (vms-jd-router.tf), with virtio NICs: vmbr0 (eno2) is the LAN
# trunk and vmbr1 (eno1) is the WAN.
#
# The guest names its interfaces by MAC (LINDS-Ansible
# roles/router/files/linds), so the order of the devices does not matter.
#
# Apply with targets (README.md):
#   terraform apply \
#     -target=proxmox_storage_directory.linds_local \
#     -target=proxmox_virtual_environment_vm.linds_router

# The content types of the `local` storage of linds-proxmox-01. The router
# needs "import" for the cloud image and "snippets" for cloud-init.
resource "proxmox_storage_directory" "linds_local" {
  provider = proxmox.linds

  id      = "local"
  path    = "/var/lib/vz"
  content = ["snippets", "backup", "iso", "vztmpl", "import"]
  shared  = false
}

resource "proxmox_virtual_environment_download_file" "debian_cloud_linds" {
  provider = proxmox.linds

  content_type = "import"
  datastore_id = proxmox_storage_directory.linds_local.id
  node_name    = local.nodes.linds.name
  file_name    = "debian-13-genericcloud-amd64.qcow2"
  url          = "https://cloud.debian.org/images/cloud/trixie/latest/debian-13-genericcloud-amd64.qcow2"
  # "latest" moves. The file is read only at VM create time, so do not download
  # it again at each plan.
  overwrite           = false
  overwrite_unmanaged = true
}

resource "proxmox_virtual_environment_vm" "linds_router" {
  provider  = proxmox.linds
  name      = "LINDS-Router-01"
  vm_id     = 114
  tags      = ["router"]
  node_name = local.nodes.linds.name

  # cloud-init installs the guest agent at the first boot, so the first apply
  # waits for it.
  agent {
    enabled = true
    timeout = "5m"
  }

  # Four cores on NUMA node 0, where the NICs of the host are (locals.tf).
  cpu {
    type         = "host"
    architecture = "x86_64"
    cores        = 4
    flags        = local.guest_cpu_flags
    affinity     = local.linds_numa[0]
  }

  # 6 GiB. The MemoryMax of Suricata in LINDS-Ansible
  # (roles/router/files/etc/systemd/system/suricata.service.d/memory.conf) is
  # set for this value. Change the two together.
  memory {
    dedicated = 6144
    floating  = 0 # ballooning off
  }

  bios          = "ovmf"
  machine       = "q35"
  on_boot       = true
  scsi_hardware = "virtio-scsi-single"
  boot_order    = ["scsi0"]

  # A change of an attribute must not restart the router.
  reboot_after_update = false

  # Proxmox refuses to remove this VM or its disks. To restore a backup over
  # it, first run `qm set 114 --protection 0`.
  protection = true

  # First to start: the other guests need it for DHCP, DNS and the tunnel.
  startup {
    order = "1"
  }

  efi_disk {
    datastore_id      = local.datastores.linds
    type              = "4m"
    pre_enrolled_keys = false # no secure boot
  }

  # The serial console of the Proxmox web UI (`qm terminal 114`). Use it when
  # the network does not work.
  serial_device {
    device = "socket"
  }

  disk {
    datastore_id = local.datastores.linds
    interface    = "scsi0"
    import_from  = proxmox_virtual_environment_download_file.debian_cloud_linds.id
    size         = 16
    cache        = "none"
    discard      = "on"
    iothread     = true
    ssd          = true
  }

  initialization {
    datastore_id = local.datastores.linds
    interface    = "ide2"

    # The address of the management NIC for the first boot. After that,
    # LINDS-Ansible sets the same address (30-mgmt0.network).
    ip_config {
      ipv4 {
        address = "10.3.1.250/24"
        gateway = "10.3.1.1"
      }
    }

    dns {
      servers = ["10.3.1.1"]
    }

    user_data_file_id = proxmox_virtual_environment_file.linds_router_cloud_config.id
  }

  # net0: the management NIC on VLAN 300. Its link is down. It stays in the
  # list so that the two NICs below keep their numbers.
  network_device {
    bridge       = "vmbr0"
    model        = "virtio"
    mac_address  = "BC:24:11:06:01:00"
    vlan_id      = 300
    firewall     = false
    disconnected = true # since the cutover; see lifecycle
  }

  # net1: the LAN trunk, untagged 192.168.6.0/24 and the tagged VLANs 36, 80,
  # 110 and 300.
  network_device {
    bridge       = "vmbr0"
    model        = "virtio"
    mac_address  = "BC:24:11:06:01:01"
    queues       = 4
    firewall     = false
    disconnected = false # since the cutover; see lifecycle
  }

  # net2: the WAN (vmbr1 = eno1, the NBN port).
  network_device {
    bridge       = "vmbr1"
    model        = "virtio"
    mac_address  = "BC:24:11:06:01:02"
    queues       = 4
    firewall     = false
    disconnected = false # since the cutover; see lifecycle
  }

  operating_system {
    type = "l26"
  }

  lifecycle {
    # The site's router: never destroyed by an apply.
    prevent_destroy = true
    ignore_changes = [
      # The image is only read at create time.
      disk[0].import_from,
      # `qm set 114 --netN` on the host sets which links are up. An apply does not
      # change them, so it cannot stop the LAN or the WAN of the site.
      network_device[0].disconnected,
      network_device[1].disconnected,
      network_device[2].disconnected,
    ]
  }
}

# The cloud-init of LINDS-Router-01, the same as that of JD-Router-01
# (vms-jd-router.tf).

resource "proxmox_virtual_environment_file" "linds_router_cloud_config" {
  provider = proxmox.linds

  content_type = "snippets"
  datastore_id = proxmox_storage_directory.linds_local.id
  node_name    = local.nodes.linds.name

  source_raw {
    data      = <<-EOT
      #cloud-config
      hostname: linds-router-01
      fqdn: linds-router-01.linds.com.au
      preserve_hostname: false
      manage_etc_hosts: true
      timezone: Australia/Melbourne

      disable_root: true
      ssh_pwauth: false
      users:
        - name: jayden
          groups: [adm, sudo]
          sudo: "ALL=(ALL) NOPASSWD:ALL"
          shell: /bin/bash
          lock_passwd: true
          ssh_authorized_keys:
            - "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQDPWOKxGwpEJ/BU5h71sdPWdnuTgZzx4KRlApHZpoPJUYwDQUHYCXCHsbRrgRUTOuzCJ0Z5HAkDRBUJP8duHgtW7heCv2Emb5HfIbQFierkJnaSwjT68B9JNS8z4w6nNUPViXlPn4IN/hmt2YAWts1i+7xQf0laxyZiHvqm2CQyKUpWYg5KrGgLurZdatDAfEcTgxmVB2OzEH9JREn9pW/9wYIB3dJX5Exvbq8y4ptDiTx2q42DRybHVifIKkAKxOE/pvfTIN++7IKXq6G8uWKefrHLDzdyzpXIg+yqN/uWHb0rWRVe6wmI5EwIlL0jdro/3skbw3bSORDIpZaMWZL+F18HhNW9eW7vKGK2heWzehBlUmmwXJiR3C6qmLiv+lBMvgGB/UZ4eA9x5hvVdQ8WQDJnzdjXhnsmd9yS9btGsm4Gqz+WQGYPHs2GsLMfWlY5TAxM/Qn2Q4SDj7/QHjGsGMYQ+RhHchdjEART8Tiae/+SuA0BZxVPO6QDwLPCYVs= root@jd-dev-01"

      write_files:
        - path: /etc/cloud/cloud.cfg.d/99-disable-network-config.cfg
          permissions: "0644"
          content: |
            # Ansible (LINDS-Ansible roles/router) owns networking from the
            # second boot on. Written by Terraform cloud-init.
            network: {config: disabled}

      package_update: true
      package_upgrade: true
      packages:
        - qemu-guest-agent
        - python3
        - python3-apt
      runcmd:
        - systemctl enable --now qemu-guest-agent
    EOT
    file_name = "linds-router-01.cloud-config.yaml"
  }
}
