# The Windows Server template for Proxmox. It installs Windows Server from an
# ISO on the node, adds the VirtIO drivers and the guest agent, and runs
# sysprep.
#
#   packer init .
#   packer build -var-file=packer_linds.pkrvars.hcl .
#
# NOTE: The computer that runs Packer needs xorriso.
#
# A clone starts with a random name, DHCP and the password admin_password.
# When setup is complete, WinRM is open on 5985 to winrm_allowed_sources.
# LINDS-Ansible does the rest (docs/windows).

packer {
  required_plugins {
    proxmox = {
      version = "~> 1.2"
      source  = "github.com/hashicorp/proxmox"
    }
  }
}

locals {
  # Everything on the answer-file CD. Setup looks for Autounattend.xml in the
  # root of every removable drive; the first-logon command finds bootstrap.ps1
  # the same way.
  unattend_cd = {
    "Autounattend.xml" = templatefile("${path.root}/files/Autounattend.xml.pkrtpl.hcl", {
      admin_password = var.admin_password
      image_name     = var.windows_image_name
      virtio_os_dir  = var.virtio_os_dir
      time_zone      = var.time_zone
    })
    "bootstrap.ps1" = file("${path.root}/files/bootstrap.ps1")
  }
}

source "proxmox-iso" "windows" {
  proxmox_url              = var.proxmox_url
  username                 = var.proxmox_username
  password                 = var.proxmox_password
  node                     = var.proxmox_node
  insecure_skip_tls_verify = true

  vm_id                = var.template_vm_id
  vm_name              = "packer-${var.template_name}"
  template_name        = var.template_name
  template_description = "${var.windows_image_name}, built by Packer"

  # All three CDs are SATA: Windows Setup reads AHCI without extra drivers,
  # which it cannot do for a virtio-scsi CD before the drivers are loaded.
  boot_iso {
    type     = "sata"
    index    = 0
    iso_file = var.windows_iso_file
    unmount  = true
  }

  additional_iso_files {
    type     = "sata"
    index    = 1
    iso_file = var.virtio_iso_file
    unmount  = true
  }

  additional_iso_files {
    type             = "sata"
    index            = 2
    cd_content       = local.unattend_cd
    cd_label         = "UNATTEND"
    iso_storage_pool = "local"
    unmount          = true
  }

  # UEFI Windows media asks "Press any key to boot from CD or DVD" and gives up
  # after a few seconds.
  boot_wait    = "3s"
  boot_command = ["<spacebar><wait><spacebar><wait><spacebar><wait><spacebar><wait><spacebar><wait><spacebar>"]

  cores      = 4
  sockets    = 1
  cpu_type   = "host"
  memory     = 8192
  os         = "win11"
  bios       = "ovmf"
  machine    = "q35"
  qemu_agent = true

  # A real EFI variable store with Microsoft's keys enrolled, so Secure Boot is
  # on. The older Windows guests here have none, which is why they log a failed
  # Secure Boot update every few hours.
  efi_config {
    efi_storage_pool  = var.proxmox_storage_pool
    efi_type          = "4m"
    pre_enrolled_keys = true
  }

  scsi_controller = "virtio-scsi-single"

  disks {
    type         = "scsi"
    disk_size    = var.disk_size
    storage_pool = var.proxmox_storage_pool
    format       = var.disk_format
    io_thread    = true
    discard      = true
    ssd          = true
  }

  network_adapters {
    bridge = "vmbr0"
    model  = "virtio"
    # 0: untagged, as the JD servers are on vmbr0.
    vlan_tag = var.build_vlan == 0 ? "" : tostring(var.build_vlan)
    firewall = false
  }

  # WinRM over plain HTTP with Basic authentication, for the build only:
  # bootstrap.ps1 turns it on and clone-first-boot.ps1 turns it off again on
  # every clone's first boot.
  communicator   = "winrm"
  winrm_username = "Administrator"
  winrm_password = var.admin_password
  winrm_port     = 5985
  winrm_use_ssl  = false
  winrm_timeout  = "90m"
}

build {
  name    = "windows-server"
  sources = ["source.proxmox-iso.windows"]

  # The guest tools install drivers; clear the pending restart before sysprep,
  # which refuses to run with one outstanding.
  provisioner "windows-restart" {
    restart_timeout = "15m"
  }

  provisioner "powershell" {
    inline = ["New-Item -ItemType Directory -Path C:\\Windows\\Setup\\Scripts -Force | Out-Null"]
  }

  # What a clone needs on its first boot. See the comments in each file.
  provisioner "file" {
    content = templatefile("${path.root}/files/clone-unattend.xml.pkrtpl.hcl", {
      admin_password = var.admin_password
      time_zone      = var.time_zone
    })
    destination = "C:/Windows/Panther/clone-unattend.xml"
  }

  provisioner "file" {
    source      = "${path.root}/files/clone-first-boot.ps1"
    destination = "C:/Windows/Setup/Scripts/clone-first-boot.ps1"
  }

  provisioner "file" {
    content = templatefile("${path.root}/files/clone-open-winrm.ps1.pkrtpl.hcl", {
      allowed_sources = join(", ", [for s in split(",", var.winrm_allowed_sources) : "'${trimspace(s)}'"])
    })
    destination = "C:/Windows/Setup/Scripts/clone-open-winrm.ps1"
  }

  # So that a clone's C: can grow to the size of its disk.
  provisioner "powershell" {
    script = "${path.root}/files/os-partition-last.ps1"
  }

  provisioner "powershell" {
    script = "${path.root}/files/seal.ps1"
  }
}
