resource "proxmox_virtual_environment_vm" "this" {
  name      = var.name
  vm_id     = var.vm_id
  node_name = var.node_name

  # The output `addresses` reads the DHCP address of the guest through the agent.
  agent {
    enabled = true
  }

  # -nested-virt hides the virtualization of the CPU. With it, Windows Server
  # 2025 starts its own hypervisor, and the idle VM uses about ten times the
  # CPU. On an Intel host, Proxmox adds hv_evmcs itself.
  cpu {
    type         = "host"
    architecture = "x86_64"
    cores        = var.cores
    numa         = var.numa
    affinity     = var.affinity
    flags        = concat(["-nested-virt"], var.cpu_flags)
  }

  memory {
    dedicated = var.memory
    floating  = 0 # ballooning off
  }

  bios = "ovmf"
  # Pinned, as the template is: Windows notices when its chipset version moves.
  machine = "pc-q35-11.0+pve2"
  on_boot = true

  protection = var.protection

  # A change of an attribute must not restart a server.
  reboot_after_update = false

  boot_order    = ["scsi0"]
  scsi_hardware = "virtio-scsi-single"

  # A Windows OS type gives the guest a hardware clock in local time. Without
  # it, the clock is hours wrong after a start, and Kerberos fails.
  operating_system {
    type = "win11"
  }

  startup {
    order    = tostring(var.startup.order)
    up_delay = tostring(var.startup.up_delay)
  }

  clone {
    vm_id = var.template_vm_id
  }

  # Matches the template: a real EFI variable store with Secure Boot on.
  efi_disk {
    datastore_id      = var.datastore_id
    type              = "4m"
    pre_enrolled_keys = true
  }

  # The disk of the template is 60 GB. Windows extends C: to this size on the
  # first boot.
  disk {
    datastore_id = var.datastore_id
    interface    = "scsi0"
    size         = var.disk_size
    cache        = "none"
    discard      = "on"
    iothread     = true
    ssd          = true
  }

  network_device {
    bridge  = "vmbr0"
    model   = "virtio"
    queues  = var.network_queues
    vlan_id = var.vlan_id
  }

  lifecycle {
    prevent_destroy = true
    # The clone source is only read at create time. LINDS-Ansible attaches the
    # data disk of a file server, and Terraform must not detach it. So
    # Terraform sets the disk of a new VM only.
    ignore_changes = [clone, disk]
  }
}
