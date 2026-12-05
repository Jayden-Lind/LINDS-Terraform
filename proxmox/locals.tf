locals {
  nodes = {
    jd = {
      name    = "jd-proxmox-02"
      address = "10.0.50.246"
    }
    linds = {
      name    = "linds-proxmox-01"
      address = "192.168.6.205"
    }
  }

  # Ubuntu LTS template built by ../packer. Cloned guests reference it by ID.
  ubuntu_template_vm_id = 150

  # The Windows Server 2025 template of ../packer/windows. Each node has one
  # with this VMID.
  windows_template_vm_id = 160

  # The CPU list of each CCD of jd-proxmox-02. A VM on one CCD keeps its data in
  # one L3 cache.
  jd_ccd = { for n in range(8) : n => "${n * 8}-${n * 8 + 7},${n * 8 + 64}-${n * 8 + 71}" }

  # The CPU list of each NUMA node of linds-proxmox-01. A VM on one node keeps
  # its memory there.
  linds_numa = {
    0 = join(",", range(0, 40, 2))
    1 = join(",", range(1, 40, 2))
  }

  # The default datastore for guests at each site.
  datastores = {
    jd    = "ssd-mixed" # ZFS raidz1 on VM pool
    linds = "local-lvm"
  }

  # The mitigations for speculative execution are off: all guests are trusted.
  # +pcid, +pdpe1gb and +aes give the guests PCID, 1 GiB pages and AES-NI.
  #
  # CAUTION: QEMU reads a CPU flag only when it starts. A reboot from inside the
  # guest does not apply a change: stop and start the VM. See README.md.
  #
  # WARNING: A change to this list restarts JD-Torrent-01 and JD-Jump-01, and
  # Terraform runs on JD-Jump-01. First set the new value on those VMs with
  # `qm set <vmid> --cpu ...`. The provider then has nothing to apply.
  guest_cpu_flags = [
    "-md-clear",
    "+pcid",
    "-spec-ctrl",
    "-ssbd",
    "-ibpb",
    "-virt-ssbd",
    "-amd-ssbd",
    "-amd-no-ssb",
    "+pdpe1gb",
    "-hv-tlbflush",
    "-hv-evmcs",
    "+aes",
  ]
}
