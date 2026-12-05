# The Talos image factory schematics, one for each CPU vendor: AMD at JD and
# Intel at LINDS. Both have the same kernel arguments, so both get the same
# image.
#
# The mitigations for speculative execution are off, and so is the kernel
# hardening that costs CPU time: all workloads are trusted.
#
# NOTE: A Talos node is a KVM guest. Set P-states, C-states and the IOMMU on
# the Proxmox hosts, not here.
#
# To check a change on a node:
#   talosctl dmesg | grep -iE 'unknown kernel command|malformed|unknown option'
#
# WARNING: The schematic ID is a hash of the list. A new order gives a new
# installer image on each node. Add to the end of a group. Do not sort.

locals {
  talos_kernel_args_guest = [
    # ===== CPU vulnerability mitigations =====
    # WARNING: Keep nopti. Talos boots with pti=on, and mitigations=off does not
    # turn that off.
    "mitigations=off",
    "nopti",

    # ===== Kernel hardening with a runtime cost =====
    "init_on_alloc=0",
    "init_on_free=0",
    "randomize_kstack_offset=off",
    # A bounds check on each copy to and from user space.
    "hardened_usercopy=off",
    "slub_debug=-",

    # ===== Security modules and audit =====
    # security=none removes SELinux and AppArmor.
    "security=none",
    "apparmor=0",
    "audit=0",
    "talos.auditd.disabled=1",

    # ===== Memory =====
    "transparent_hugepage=madvise",
    "transparent_hugepage_shmem=advise",
    "default_hugepagesz=2M",

    # ===== Clock =====
    # QEMU does not say that the TSC is invariant, so tell the kernel to trust it.
    "tsc=reliable",
    "clocksource=tsc",

    # ===== RCU and timer tick =====
    "rcupdate.rcu_expedited=1",
    "skew_tick=1",

    # ===== Boot =====
    "nomodeset",
    "raid=noautodetect",
    "cgroup_no_v1=all",
    "random.trust_cpu=on",
    "random.trust_bootloader=on",
    # Covers early boot only: once Talos is up it sets kernel.panic to 10.
    "panic=1",

    # ===== Talos console =====
    # No dashboard on the VM console: it used CPU time and nobody reads it.
    # `talosctl dashboard` still works.
    "talos.dashboard.disabled=1",
  ]

  talos_kernel_args = {
    amd   = local.talos_kernel_args_guest
    intel = local.talos_kernel_args_guest
  }

  # iscsi-tools: iscsid and iscsiadm for democratic-csi.
  # qemu-guest-agent: the Proxmox guest agent.
  # NOTE: nfs-utils is not installed, so an NFS version 3 mount needs `nolock`.
  talos_system_extensions = [
    "siderolabs/iscsi-tools",
    "siderolabs/qemu-guest-agent",
  ]
}

resource "talos_image_factory_schematic" "this" {
  for_each = local.talos_kernel_args

  schematic = yamlencode({
    customization = {
      extraKernelArgs = each.value
      systemExtensions = {
        officialExtensions = local.talos_system_extensions
      }
    }
  })
}

# The boot ISOs from the image factory, on the ISO storage of each site. The
# file name has the Talos version, so a new version downloads a new ISO.
#
# NOTE: Use the factory image of the schematic, not the release ISO. Then
# maintenance mode has the same kernel arguments and extensions.

resource "proxmox_virtual_environment_download_file" "talos_iso_jd" {
  content_type = "iso"
  datastore_id = "local"
  node_name    = local.nodes.jd.name
  file_name    = "talos-${local.talos_version}-amd.iso"
  url          = "https://factory.talos.dev/image/${talos_image_factory_schematic.this["amd"].id}/${local.talos_version}/metal-amd64.iso"
}

resource "proxmox_virtual_environment_download_file" "talos_iso_linds" {
  provider = proxmox.linds

  content_type = "iso"
  datastore_id = "local"
  node_name    = local.nodes.linds.name
  file_name    = "talos-${local.talos_version}-intel.iso"
  url          = "https://factory.talos.dev/image/${talos_image_factory_schematic.this["intel"].id}/${local.talos_version}/metal-amd64.iso"
}
