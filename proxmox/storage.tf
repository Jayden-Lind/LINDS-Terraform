# The storages of jd-proxmox-02 as Proxmox sees them (/etc/pve/storage.cfg).
#
# NOTE: These resources do not make or change a ZFS pool. If you remove one,
# Proxmox forgets the storage and the data stays. See nfs.tf and README.md.

resource "proxmox_storage_directory" "local" {
  id   = "local"
  path = "/var/lib/vz"
  # "import" lets the API put a cloud image in a VM disk. JD-Router-01 uses it.
  content = ["snippets", "backup", "iso", "vztmpl", "import"]
  shared  = false
}

resource "proxmox_storage_lvmthin" "local_lvm" {
  id           = "local-lvm"
  volume_group = "pve"
  thin_pool    = "data"
  content      = ["rootdir", "images"]
}

# VM: raidz1 of three SATA SSDs. It has the disk of each guest, the S3 dataset
# and the NFS datasets.
resource "proxmox_storage_zfspool" "ssd_mixed" {
  id       = "ssd-mixed"
  zfs_pool = "VM"
  content  = ["rootdir", "images"]
  # New zvols are sparse, as storage.cfg on the host says. Without this line, an
  # apply turns that off.
  thin_provision = true
}

# NAS-SSD: 5-wide raidz1 of 4 TB SATA SSDs.
# Single consumer: the 14.2 TiB zvol attached to JD-DC-01 as scsi1.
resource "proxmox_storage_zfspool" "nas_ssd" {
  id       = "NAS-SSD"
  zfs_pool = "NAS-SSD"
  content  = ["rootdir", "images"]
  nodes    = [local.nodes.jd.name]
}

# HDD-20T: 2-way mirror of 20 TB spinners, exported over NFS as /mnt/HDD.
resource "proxmox_storage_zfspool" "hdd_20t" {
  id       = "hdd-20t"
  zfs_pool = "HDD-20T"
  content  = ["rootdir", "images"]
  nodes    = [local.nodes.jd.name]
}

# A leftover of jd-proxmox-01, a node that is gone. It is here so that the
# state shows it. To remove it, run `pvesm remove NAS`.
resource "proxmox_storage_lvmthin" "nas_orphan" {
  id           = "NAS"
  volume_group = "NAS"
  thin_pool    = "NAS"
  content      = ["rootdir", "images"]
  nodes        = ["jd-proxmox-01"]
}
