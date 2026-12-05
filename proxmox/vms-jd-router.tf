# JD-Router-01 (1101): the JD router, Debian 13.
#
# - The disk comes from the Debian genericcloud image, through the API. The
#   image is read only at create time.
# - The WAN is VF 0 of the ConnectX-4 Lx (hostpci0). sriov-wan-setup.service
#   on the host makes the VF. hostpci keeps the VM on this host, and a change
#   to it needs a stop and a start.
# - The LAN trunk is the only network_device.
#
# The guest names its interfaces by MAC (LINDS-Ansible roles/router), so the
# order of the devices does not matter.

resource "proxmox_virtual_environment_download_file" "debian_cloud_jd" {
  content_type = "import"
  datastore_id = "local"
  node_name    = local.nodes.jd.name
  file_name    = "debian-13-genericcloud-amd64.qcow2"
  url          = "https://cloud.debian.org/images/cloud/trixie/latest/debian-13-genericcloud-amd64.qcow2"
  # "latest" moves. The file is read only at VM create time, so do not download
  # it again at each plan.
  overwrite           = false
  overwrite_unmanaged = true
}

resource "proxmox_virtual_environment_vm" "jd_router" {
  name      = "JD-Router-01"
  vm_id     = 1101
  tags      = ["router"]
  node_name = local.nodes.jd.name

  # cloud-init installs the guest agent at the first boot, so the first apply
  # waits for it.
  agent {
    enabled = true
    timeout = "5m"
  }

  cpu {
    type         = "host"
    architecture = "x86_64"
    cores        = 4
    numa         = true
    affinity     = "8-15"
    flags        = local.guest_cpu_flags
  }

  # 6 GiB, for Suricata and the DNS cache.
  memory {
    dedicated = 6144
    floating  = 0 # ballooning off
  }

  # NOTE: KSM is off for this VM (`qm set 1101 --allow-ksm 0`). The provider
  # has no attribute for it. Run the command again after a rebuild.

  bios          = "ovmf"
  machine       = "q35"
  on_boot       = true
  scsi_hardware = "virtio-scsi-single"
  boot_order    = ["scsi0"]

  # A change of an attribute must not restart the router.
  reboot_after_update = false

  startup {
    order = "1"
  }

  # A virtual watchdog: if the guest kernel stops, QEMU resets the VM.
  # A change here applies at the next stop and start of the VM.
  watchdog {
    enabled = true
    model   = "i6300esb"
    action  = "reset"
  }

  efi_disk {
    datastore_id      = local.datastores.jd
    type              = "4m"
    pre_enrolled_keys = false # no secure boot
  }

  # The serial console of the Proxmox web UI (`qm terminal 1101`).
  serial_device {
    device = "socket"
  }

  disk {
    datastore_id = local.datastores.jd
    interface    = "scsi0"
    import_from  = proxmox_virtual_environment_download_file.debian_cloud_jd.id
    size         = 16
    cache        = "none"
    discard      = "on"
    iothread     = true
    ssd          = true
  }

  initialization {
    datastore_id = local.datastores.jd
    interface    = "ide2"

    # The address from the build. Ansible manages the addresses.
    ip_config {
      ipv4 {
        address = "10.0.53.250/24"
        gateway = "10.0.53.1"
      }
    }

    dns {
      servers = ["10.0.53.1"]
    }

    user_data_file_id = proxmox_virtual_environment_file.jd_router_cloud_config.id
  }

  # The LAN trunk: untagged 10.0.50.0/24 and the tagged VLANs 51, 52, 53, 58
  # and 99. The bridge has the VIDs 50 to 100 (network.tf).
  network_device {
    bridge       = "vmbr0"
    model        = "virtio"
    mac_address  = "BC:24:11:01:11:01"
    queues       = 4
    firewall     = false
    disconnected = false
  }

  hostpci {
    device = "hostpci0"
    id     = "0000:c2:00.2"
    pcie   = true
  }

  operating_system {
    type = "l26"
  }

  lifecycle {
    # Off until cutover so the build can be torn down and redone. Every other
    # guest in this file has it on; flip it when this becomes the router.
    prevent_destroy = false
    # The image is only read at create time.
    ignore_changes = [disk[0].import_from]
  }
}

# The cloud-init of JD-Router-01: the host name, one user with the SSH key,
# the guest agent and Python for Ansible. LINDS-Ansible roles/router does all
# the rest, so no secret is on the `local` datastore.
#
# NOTE: 99-disable-network-config.cfg applies from the second boot. The first
# boot uses the static address from Proxmox, and Ansible connects to it.

resource "proxmox_virtual_environment_file" "jd_router_cloud_config" {
  content_type = "snippets"
  datastore_id = "local"
  node_name    = local.nodes.jd.name

  source_raw {
    data      = <<-EOT
      #cloud-config
      hostname: jd-router-01
      fqdn: jd-router-01.linds.com.au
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
    file_name = "jd-router-01.cloud-config.yaml"
  }
}
