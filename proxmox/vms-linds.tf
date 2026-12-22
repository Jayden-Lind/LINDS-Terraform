# The LINDS site (linds-proxmox-01, 192.168.6.205). The Talos workers are
# 10.3.1.100 and 10.3.1.101, with the label datacenter=linds.
#
# NOTE: Terraform manages only the guests of this host, and the content types
# of its `local` storage (vms-linds-router.tf).

module "talos_workers_linds" {
  source = "./modules/talos-node"

  providers = {
    proxmox = proxmox.linds
  }

  nodes = {
    "talos-linds-worker-01" = { mac_address = "02:24:11:d4:f3:e1", affinity = local.linds_numa[0] }
    "talos-linds-worker-02" = { mac_address = "02:24:11:d4:f3:e2", affinity = local.linds_numa[0] }
  }

  role           = "worker"
  node_name      = local.nodes.linds.name
  datastore_id   = local.datastores.linds
  cores          = 4
  memory         = 16384
  cpu_flags      = local.guest_cpu_flags
  vlan_id        = 300
  network_queues = 4
  cdrom_file_id  = proxmox_virtual_environment_download_file.talos_iso_linds.id
}

resource "proxmox_virtual_environment_vm" "linds_plex" {
  provider  = proxmox.linds
  name      = "LINDS-Plex-01"
  node_name = local.nodes.linds.name

  cpu {
    type         = "host"
    architecture = "x86_64"
    cores        = 4
    affinity     = local.linds_numa[1]
  }

  memory {
    dedicated = 8192
  }

  bios          = "ovmf"
  machine       = "q35"
  scsi_hardware = "virtio-scsi-single"

  clone {
    vm_id = local.ubuntu_template_vm_id
  }

  initialization {
    ip_config {
      ipv4 {
        address = "dhcp"
      }
    }
  }

  disk {
    datastore_id = local.datastores.linds
    interface    = "scsi0"
    size         = 20
    iothread     = true
    discard      = "on"
    ssd          = true
  }

  # One queue pair for each vCPU. With one pair, one vCPU handles all packets.
  network_device {
    bridge  = "vmbr0"
    model   = "virtio"
    queues  = 4
    vlan_id = 300
  }

  lifecycle {
    ignore_changes = [clone]
  }
}

resource "proxmox_virtual_environment_vm" "linds_torrent" {
  provider  = proxmox.linds
  name      = "LINDS-Torrent-02"
  node_name = local.nodes.linds.name

  cpu {
    type         = "host"
    architecture = "x86_64"
    cores        = 4
    affinity     = local.linds_numa[0]
  }

  memory {
    dedicated = 8192
  }

  bios          = "ovmf"
  machine       = "q35"
  scsi_hardware = "virtio-scsi-single"

  disk {
    datastore_id = local.datastores.linds
    interface    = "scsi0"
    size         = 16
    iothread     = true
    discard      = "on"
    ssd          = true
  }

  clone {
    vm_id = 151
  }

  initialization {
    ip_config {
      ipv4 {
        address = "10.0.36.2/24"
        gateway = "10.0.36.1"
      }
    }
  }

  startup {
    order      = "10"
    up_delay   = "60"
    down_delay = "60"
  }

  network_device {
    bridge  = "vmbr0"
    model   = "virtio"
    queues  = 4
    vlan_id = 36
  }

  lifecycle {
    ignore_changes = [
      clone,
      initialization,
    ]
  }
}

# LINDS-DC2 (112): a domain controller and DNS server, cloned from the Windows
# template (../packer/windows). LINDS-Ansible names it, joins it to the domain
# and promotes it (docs/windows).
module "linds_dc2" {
  source    = "./modules/windows-server"
  providers = { proxmox = proxmox.linds }

  name           = "LINDS-DC2"
  vm_id          = 112
  node_name      = local.nodes.linds.name
  datastore_id   = local.datastores.linds
  template_vm_id = local.windows_template_vm_id

  cores     = 4
  affinity  = local.linds_numa[1]
  memory    = 8192
  disk_size = 100

  network_queues = 4
  vlan_id        = 300

  startup = { order = 10, up_delay = 30 }
}

# LINDS-DC (113): a domain controller, the CA and the LINDS file server, cloned
# from the Windows template. It replaced VM 102, which stays switched off.
#
# NOTE: The NAS data disk (NAS:vm-113-disk-0) is not in Terraform.
# LINDS-Ansible attaches it (playbooks/windows/data-disk.yml).
module "linds_dc" {
  source    = "./modules/windows-server"
  providers = { proxmox = proxmox.linds }

  name           = "LINDS-DC"
  vm_id          = 113
  node_name      = local.nodes.linds.name
  datastore_id   = local.datastores.linds
  template_vm_id = local.windows_template_vm_id

  cores     = 8
  affinity  = local.linds_numa[1]
  memory    = 16384
  disk_size = 100

  network_queues = 8
  vlan_id        = 300

  startup = { order = 10, up_delay = 30 }

  # The VM owns the data disk. If Proxmox removes the VM, it deletes the disk.
  protection = true
}
