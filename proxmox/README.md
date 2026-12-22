# proxmox

This root module manages `jd-proxmox-02` (10.0.50.246), the guests on
`linds-proxmox-01`, and the Talos and Cilium cluster on both hosts.

## Layout

| File | Contents |
| --- | --- |
| `versions.tf` | The Terraform and provider versions, and the S3 backend |
| `providers.tf` | The Proxmox provider of each site, and the Helm provider |
| `variables.tf` | The input variables |
| `locals.tf` | The node addresses, the datastores, the CPU lists and the CPU flags of the guests |
| `storage.tf` | The storages that Proxmox knows on `jd-proxmox-02` |
| `nfs.tf`, `templates/` | `/etc/exports` on `jd-proxmox-02` |
| `network.tf` | `vmbr0` and `vmbr0.53` on `jd-proxmox-02` |
| `vms-jd.tf` | The guests at JD |
| `vms-jd-router.tf` | JD-Router-01 (1101): the image, the VM and its cloud-init |
| `vms-linds.tf` | The guests at LINDS |
| `vms-linds-router.tf` | LINDS-Router-01 (114): the image, the VM, its cloud-init, and the content types of the `local` storage |
| `guests-adopted.tf` | The guests that were made by hand or by Packer: the templates, LINDS-Truenas-01, JD-Backup-01 and the old VMs that are switched off |
| `modules/talos-node/` | The VM of a Talos node |
| `modules/windows-server/` | The VM of a Windows server |
| `talos-schematic.tf` | The image factory schematics and the boot ISOs |
| `talos.tf` | The machine configs, the bootstrap and the kubeconfig |
| `cilium.tf` | The Helm release of Cilium and its BGP resources |
| `outputs.tf` | The cluster credentials, the installer images and the VM IDs |

## How to use it

1. Copy `terraform.tfvars.example` to `terraform.tfvars` and
   `backend.conf.example` to `backend.conf`. Put your values in them. Git
   ignores the two files.
2. Run `terraform init -backend-config=backend.conf`.
3. Run `terraform plan`.
4. Apply with targets, for example
   `terraform apply -target=module.linds_dc2`.

Use an API token (`proxmox_api_token`). To make one, run
`pveum user token add root@pam terraform --privsep 0` on the host. If there is
no token, the provider uses the user name and the password.

**CAUTION:** Read the plan before an apply without targets. It changes each
guest that does not agree with the code.

**NOTE:** A merge to `main` applies the Talos and Cilium changes. See
[`../deploy`](../deploy). Apply all other changes by hand.

## Safety

- **The state is in versitygw (`jd-s3-01`)**, a container on the host that
  this module manages. [`../bootstrap`](../bootstrap) manages that container.
  The backend locks with `use_lockfile`, so a second plan waits for the first.
- **Terraform does not manage ZFS.** `storage.tf` tells Proxmox that a pool
  exists. If you remove a storage resource, Proxmox forgets the storage and
  the data stays. Change pools and datasets with `zfs` on the host.
  LINDS-Ansible (`roles/proxmox`) sets the dataset properties.
- **`/etc/exports` is the only file that Terraform writes on the host**
  (`nfs.tf`, over SSH). Set `manage_nfs_exports = false` to stop that.
- **The mitigations are off.** The CPU flags of the guests (`locals.tf`) and
  the Talos kernel arguments (`talos-schematic.tf`) turn off the mitigations
  for speculative execution and most kernel hardening. All workloads are
  trusted. Do not use these files where code is not trusted.
- **The control plane is set for one node.** `kube-scheduler` and
  `kube-controller-manager` have `leader-elect=false` (`talos.tf`). Set both
  to `true` before you add a second control plane node.
- **A Talos schematic ID is a hash of its content.** A new order of
  `extraKernelArgs` gives a new installer image on each node. Add to the end.
- **The routers and the Windows servers have `prevent_destroy`.**
  LINDS-Router-01, LINDS-DC and JD-FS-01 also have the Proxmox `protection`
  flag. Proxmox then refuses to remove the VM or one of its disks. Before you
  move a disk of such a VM, set the flag to `0`.
  Terraform ignores which links of LINDS-Router-01 are up.
- **The data disks of the file servers are not in Terraform.** The module
  `windows-server` ignores `disk`. Do not add a `disk` block for a data disk:
  the provider cannot import a disk, and it would make a second volume of the
  same size. LINDS-Ansible attaches the disks
  (`playbooks/windows/data-disk.yml`). So `disk_size` is only for a new VM. To
  make `C:` larger, use `qm disk resize`, then change the code.
- **A VM reads a hardware change only when QEMU starts.** The Talos VMs, the
  Windows servers and the routers have `reboot_after_update = false`, so an
  apply leaves such a change pending. Stop and start the VM.

## Known problems

- **JD-Minecraft-01 (1110)** has SeaBIOS, i440fx, the LSI SCSI controller and
  no NIC. It also has a volume `unused0` on `local-lvm` that Terraform does
  not know.
- **The storage `NAS`** belongs to `jd-proxmox-01`, a node that is gone. To
  remove it, run `pvesm remove NAS`, then remove the resource.
- **A disk is gone in a Windows guest, but `qm config` shows it.** Look at
  the running VM: `echo -e "info block\nquit" | qm monitor <vmid> | grep
  drive-scsi1`. If there is no output, QEMU does not have the disk. Stop and
  start the VM. A reboot does not help.

## The ZFS layout of jd-proxmox-02

This is a record. Change it with `zfs` on the host.

| Pool | Layout | Notes |
| --- | --- | --- |
| `VM` | raidz1, 1×2TB + 2×600GB SATA SSD | `ashift=12`, `autotrim=on`. All guest disks |
| `NAS-SSD` | raidz1, 5×4TB Samsung 870 EVO | `ashift=12`, `autotrim=on`. Only the data disk of JD-FS-01, `vm-1113-disk-1`, with `volblocksize=32K` |
| `HDD-20T` | mirror, 2×20TB Seagate Exos | `ashift=12`, `autotrim=on`. Bulk media |

| Dataset | Properties that are not inherited |
| --- | --- |
| `VM` | `compression=zstd atime=off xattr=sa sync=standard` |
| `VM/truenas-nas` | `mountpoint=/mnt/NAS recordsize=1M compression=zstd atime=off acltype=posix` |
| `VM/truenas-nas/s3` | `recordsize=1M sync=standard`. The data of versitygw (LXC 107), which has the Terraform state |
| `VM/truenas-nas/k8s-iscsi{,/s,/v}` | Inherited. democratic-csi manages all below it |
| `NAS-SSD` | `compression=zstd atime=off` |
| `HDD-20T` | `mountpoint=/HDD-20T recordsize=1M compression=lz4 atime=off primarycache=metadata logbias=throughput sync=disabled` |
| `HDD-20T/data` | `mountpoint=/mnt/HDD recordsize=1M compression=lz4 atime=off direct=standard primarycache=all` |

- `VM` keeps sync writes. The kernel sends no cache flush to the 870 EVO of
  that pool, the one member with no power-loss protection (LINDS-Ansible
  `proxmox_drive_no_flush`).
- The ARC is 16 GiB to 64 GiB (`/etc/modprobe.d/zfs.conf`).
- sanoid makes the snapshots (`/etc/sanoid/sanoid.conf`): `VM/truenas-nas`
  and all below it, 14 daily.
- All ten pool drives are on one Adaptec ASR-81605ZQ (driver `aacraid`). It
  turns the write cache of a drive off after a command abort. LINDS-Ansible
  turns it on again (`/etc/udev/rules.d/61-drive-write-cache.rules`).
