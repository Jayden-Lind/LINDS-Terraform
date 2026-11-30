# proxmox

Everything on `jd-proxmox-02` (10.0.50.246) plus the guests on `linds-proxmox-01`,
and the Talos/Cilium cluster that runs across both.

## Layout

| File | What lives there |
| --- | --- |
| `versions.tf` | Terraform + provider version constraints, S3 backend |
| `providers.tf` | Proxmox (both sites), Helm, Kubernetes provider config |
| `variables.tf` | Input variables |
| `locals.tf` | Node addresses, datastores, shared guest CPU flags |
| `storage.tf` | Proxmox storage *registrations* (`local`, `local-lvm`, the three ZFS pools) |
| `nfs.tf` | `/etc/exports` — the only host-level thing Terraform writes |
| `templates/` | Rendered scripts used by `nfs.tf` |
| `network.tf` | `vmbr0` / `vmbr0.53` (the WAN port has no bridge) |
| `vms-jd.tf` | JD site guests |
| `vms-jd-router.tf` | JD-Router-01 (1101), the Debian router replacing JD-VyOS-01; image download + cloud-init snippet |
| `vms-linds.tf` | LINDS site guests |
| `vms-linds-router.tf` | LINDS-Router-01 (114), the LINDS router (Debian; replaced LINDS-VyOS on 2026-11-06); the `local` storage's content types on that host, image download + cloud-init snippet |
| `modules/talos-node/` | The Talos VM shape, used three times |
| `talos-schematic.tf` | Image factory schematics (AMD + Intel) |
| `talos.tf` | Machine config, bootstrap, kubeconfig |
| `cilium.tf` | Helm release and BGP custom resources |
| `guests-adopted.tf` | Guests made by hand or by Packer, adopted 2026-11-07: LINDS-Truenas-01, JD-Backup-01, the switched-off -old VMs and the templates |
| `imports.tf` | Adoption of pre-existing infrastructure (the guests in `guests-adopted.tf`) |

## Usage

```shell
terraform init -backend-config=backend.conf
terraform plan
```

`backend.conf` and `terraform.tfvars` are gitignored; copy the `.example` files.

Auth prefers an API token. Create one and set `proxmox_api_token`:

```shell
pveum user token add root@pam terraform --privsep 0
```

Username/password still works if the token is left unset.

## Things worth knowing

**State lives in versitygw (`jd-s3-01`), which runs on the host this module
manages.** That container is therefore *not* managed here — see
[`../bootstrap`](../bootstrap). The backend uses S3-native locking
(`use_lockfile`), so a second `plan`/`apply` waits for, or fails on, the
first one's lock.

**ZFS is not managed by Terraform.** Deliberately. The pools hold live data,
they were built by hand, and no provider can touch them safely — so nothing in
this module creates, alters or destroys a pool, dataset, property or snapshot.
`storage.tf` only registers the pools with Proxmox; deleting one of those
resources deregisters the storage and leaves the data untouched.

The one exception is `/etc/exports`, managed in `nfs.tf` over SSH because it has
no API. Set `manage_nfs_exports = false` to make this module purely
API-driven.

The current ZFS layout, recorded here for reference — change it with `zfs` on
the host, not from here:

| Pool | Topology | Notes |
| --- | --- | --- |
| `VM` | raidz1, 1×2TB + 2×600GB SATA SSD | `ashift=12`, `autotrim=on`. All guest disks |
| `NAS-SSD` | raidz1, 5×4TB Samsung 870 EVO | `ashift=12`, `autotrim=on`. Only the data disk of JD-FS-01, `vm-1113-disk-1`, with `volblocksize=32K`: a 16K block needs 6 sectors for 4 sectors of data on this raidz1 |
| `HDD-20T` | mirror, 2×20TB Seagate Exos | `ashift=12`, `autotrim=on`. Bulk media |

| Dataset | Non-inherited properties |
| --- | --- |
| `VM` | `compression=zstd atime=off xattr=sa sync=standard` |
| `VM/truenas-nas` | `mountpoint=/mnt/NAS recordsize=1M compression=zstd atime=off acltype=posix` |
| `VM/truenas-nas/s3` | `recordsize=1M sync=standard` — backs the versitygw LXC (107), i.e. this repo's tfstate; objects are plain files. Keeps sync writes so a crash cannot drop a saved state file or WAL segment |
| `VM/truenas-nas/k8s-iscsi{,/s,/v}` | inherits — democratic-csi owns everything below (its zvols also set `sync=disabled` themselves) |
| `NAS-SSD` | `compression=zstd atime=off` |
| `HDD-20T` | `mountpoint=/HDD-20T recordsize=1M compression=lz4 atime=off primarycache=metadata logbias=throughput sync=disabled` |
| `HDD-20T/data` | `mountpoint=/mnt/HDD recordsize=1M compression=lz4 atime=off direct=standard primarycache=all` — clients read small parts of large records, so the ARC must keep them |

Sync writes stay on for `VM`, but the kernel sends no cache flushes to the pool's
870 EVO, the one member without power-loss protection (LINDS-Ansible
`proxmox_drive_no_flush`, udev rule `62-drive-no-flush.rules`). ZFS acknowledges a
sync write once it is on all three members and flushed on the two VK0600s: about
0.35 ms instead of 2.7 ms. A host crash loses nothing; after a power loss ZFS
rebuilds whatever the 870 EVO lost from the other two members. `HDD-20T` runs
`sync=disabled`. LINDS-Ansible's `proxmox` role (`proxmox_zfs_datasets`) sets these
properties.

ARC is capped at 64 GiB with a 16 GiB floor; vdev queue depths and dirty-data
headroom are raised in `/etc/modprobe.d/zfs.conf`. Snapshots are sanoid's job
(`/etc/sanoid/sanoid.conf`): `VM/truenas-nas` recursive, 14 daily, no hourlies.

All ten pool drives hang off one Adaptec ASR-81605ZQ (a Series 8 RAID card in
PCIe slot 9, driver `aacraid`) that passes them through raw. The front bays
are cabled to it; the board's 16 onboard SATA ports are empty. Two of its
habits matter for the pools above:

- It does not advertise TRIM for the three `VM` members, all under 2 TiB
  (`READ CAPACITY(16)` returns `LBPME=0`), so `zpool status -t VM` says "trim
  unsupported" whatever `autotrim` is set to. The 4 TB drives trim normally.
- It turns a drive's write cache off after a command abort and the drive
  stays that way across reboots, which makes an 870 EVO about 14x slower at
  writes. LINDS-Ansible's `proxmox` role installs
  `/etc/udev/rules.d/61-drive-write-cache.rules` to turn it back on.

**Mitigations are off everywhere.** Both the guest CPU flags
(`locals.tf`) and the Talos kernel args (`talos-schematic.tf`) disable
speculative-execution mitigations and most kernel hardening. That is a
deliberate single-tenant homelab tradeoff; do not lift these files into
anything that runs untrusted code.

**The control plane is tuned for exactly one node.** `kube-scheduler` and
`kube-controller-manager` run with `leader-elect=false` (`talos.tf`), because
lease renewals were 90% of all API writes and each one costs etcd an fsync on
the SSD pool. Set both back to `true` *before* adding a second control plane
node. The same block narrows the API audit log to changes only and sets etcd's
`backend-batch-interval`; that last one is read only when etcd starts, and
Talos will not restart etcd through its API, so it takes effect at the control
plane's next reboot.

**Talos schematic IDs are content hashes.** Reordering `extraKernelArgs`
changes the installer image reference on every node. Append, do not reshuffle.

**`JD-Router-01` (1101) is the Debian replacement for JD-VyOS-01, built alongside
it.** Its LAN and WAN NICs are created link-down and a management NIC on VLAN 53
(10.0.53.250) carries the Ansible build (LINDS-Ansible `roles/router`), so the
full router config runs without touching the live LAN. The cutover flips the
three `disconnected` flags; the management NIC is `net0` and stays in the list
link-down rather than being removed — see the NIC-list note under JD-VyOS-01
below. `local` storage carries the `import` content type for the qcow2 import.

**`LINDS-Router-01` (114) is the LINDS router since 2026-11-06.** It was built
the same way, beside LINDS-VyOS (VM 101): management NIC on VLAN 300
(10.3.1.250), LAN and WAN NICs link-down, LINDS-Ansible `roles/router` with
`--limit linds-router-01`. A `qm` script on the host did the swap, and VM 101
was deleted afterwards. Three things differ from JD's:

- Terraform ignores the NICs' `disconnected` flags (`ignore_changes`), so an
  apply cannot take the site's LAN and WAN down to match the file. The VM has
  `prevent_destroy` and the Proxmox `protection` flag; JD-Router-01 has
  neither.
- `vms-linds-router.tf` adopts linds-proxmox-01's `local` storage with an
  `import` block to add the `import` and `snippets` content types. It is the
  one piece of that host's storage this module manages.
- Both data NICs are virtio; there is no SR-IOV at LINDS.

**`JD-VyOS-01` advertises a guest agent it does not run.** `agent: 1` is set on
VM 1100 but VyOS never starts `qemu-guest-agent`, so any read of that VM blocks
for the provider's full agent timeout. The config works around it with
`wait_for_ip { disabled = true }`, but the *initial import* has no config to
read and will sit there. Either enable the agent in VyOS
(`set service qemu-guest-agent`) or clear the flag (`qm set 1100 --agent 0`)
before adopting it.

**`JD-Minecraft-01` is the odd one out.** SeaBIOS, i440fx, LSI SCSI, no NIC, and
an orphaned `unused0` volume on `local-lvm` that Terraform does not model. Its
`scsi_hardware` is pinned to `lsi` so Terraform does not move the controller out
from under the installed guest.

**The `NAS` storage entry is dead.** It is pinned to `jd-proxmox-01`, a node that
no longer exists. Declared in `storage.tf` so it is visible rather than silently
lurking; remove with `pvesm remove NAS` when you are sure.

**`JD-FS-01` exists so SMB signing can be off.** A domain controller cannot
disable server-side signing — the Default Domain Controllers Policy requires it
— so the bulk shares move off `JD-DC-01` onto a domain member. Server 2025
still defaults to requiring signing, so it is disabled explicitly in the guest.
Single-tenant LAN; same tradeoff as the guest CPU flags.

## The bulk zvol on JD-FS-01 — done, and unmanaged on purpose

`NAS-SSD` had 6.93 TiB free against the 8.99 TiB written, so the 14.2 TiB
volume could not be copied. It moved by reassign, which is a rename:

```shell
qm shutdown 1102 && qm shutdown 1103          # both must be stopped
qm disk move 1102 scsi1 --target-vmid 1103 --target-disk scsi1
```

That is complete: the volume is now `NAS-SSD:vm-1103-disk-0` on `1103:scsi1`,
same zvol, same data, `creation Sat Aug 30 23:24 2025`.

**Do not add a matching `disk` block to `jd_fs`.** An earlier draft of this
section said to, and said `terraform plan` would then report no changes. It
does not. The volume has never been in state — neither `jd_dc` nor `jd_fs` has
ever carried a `scsi1` entry — because a reassign is a host-side rename the
provider never saw. There is no way to import a disk into an existing VM
resource, so adding the block plans as `+ disk` with no `path_in_datastore`,
and applying it would try to create a *second* 14549 GiB volume on a datastore
that cannot hold one.

Leaving it undeclared is what protects it. The provider does not touch disks it
does not model.

Rollback of the move is the same command with the VMIDs swapped, valid only
until the guest writes to the volume.

## If the disk vanishes inside Windows but `qm config` still shows it

`scsi1` was hot-unplugged from the running guest on 2026-08-14 while the config
kept listing it. Check the live machine, not the config file:

```shell
echo -e "info block\nquit" | qm monitor 1103 | grep drive-scsi1
```

No output means QEMU does not have the disk, whatever `qm config 1103` says —
Windows is right and the config is lying. `qm reboot` will not fix it and on a
guest with no agent it times out (`VM quit/powerdown failed - got timeout`).
Only a full stop/start relaunches QEMU with the device, because
`virtio-scsi-single` needs a whole new controller that PCI hotplug does not
reliably deliver to Windows.

The volume is untouched by any of this — an unplug detaches, it does not write.
