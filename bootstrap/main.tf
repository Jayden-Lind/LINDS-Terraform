# jd-s3-01 (LXC 107): the S3 backend of ../proxmox. It runs versitygw from an
# OCI image, over /mnt/NAS/s3 (dataset VM/truenas-nas/s3). The address is
# http://10.0.53.20:9000 (jd-s3-01.linds.com.au), and the web UI is on :9002.
#
# Each object is a file under /mnt/NAS/s3/buckets/<bucket>/<key>. The accounts
# of the clients are in /mnt/NAS/s3/iam/users.json.

resource "proxmox_virtual_environment_container" "s3" {
  vm_id       = 107
  node_name   = "jd-proxmox-02"
  description = "versitygw S3 gateway (OCI image, unprivileged). Holds the tfstate bucket for ../proxmox, the CNPG backups and Loki. Data: VM/truenas-nas/s3 at /data."

  unprivileged  = true
  start_on_boot = true
  started       = true

  cpu {
    cores = 2
  }

  memory {
    dedicated = 1024
    swap      = 256
  }

  console {
    type = "console"
  }

  startup {
    order = 2
  }

  initialization {
    hostname = "jd-s3-01"

    # The entrypoint of the image. It makes the versitygw command line from the
    # VGW_* variables below.
    entrypoint = "/usr/local/bin/docker-entrypoint.sh"

    dns {
      servers = ["10.0.50.1"]
    }

    ip_config {
      ipv4 {
        address = "10.0.53.20/24"
        gateway = "10.0.53.1"
      }
    }
  }

  disk {
    datastore_id = "ssd-mixed"
    size         = 4
  }

  # The data directory, a bind mount of the ZFS dataset. Do not set `size`: it
  # forces a replacement. The owner on the host is uid 100000, root in the
  # container.
  mount_point {
    volume = "/mnt/NAS/s3"
    path   = "/data"
  }

  network_interface {
    name         = "eth0"
    bridge       = "vmbr0"
    mac_address  = "BC:24:11:18:E7:A7" # MinIO's, kept so neighbours' ARP entries stayed valid
    vlan_id      = 53
    host_managed = true
  }

  environment_variables = {
    PATH = "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

    VGW_BACKEND     = "posix"
    VGW_BACKEND_ARG = "/data/buckets"
    VGW_IAM_DIR     = "/data/iam"
    VGW_PORT        = ":9000"
    # Each request must be signed for this region. Loki, the barman plugin and
    # the backend of ../proxmox use us-east-1.
    VGW_REGION     = "us-east-1"
    VGW_HEALTH     = "/health"
    VGW_QUIET      = "true"
    VGW_KEEP_ALIVE = "true"

    # Write each object as a named file and rename it: the default (O_TMPFILE and
    # linkat) is slow on ZFS. FSYNC makes each object durable before the answer.
    VGW_DISABLE_OTMP = "true"
    VGW_FSYNC        = "true"

    VGW_WEBUI_PORT        = ":9002"
    VGW_WEBUI_GATEWAYS    = "http://jd-s3-01.linds.com.au:9000"
    VGW_CORS_ALLOW_ORIGIN = "http://jd-s3-01.linds.com.au:9002"

    ROOT_ACCESS_KEY_ID     = var.s3_root_access_key
    ROOT_SECRET_ACCESS_KEY = var.s3_root_secret_key
  }

  lifecycle {
    # WARNING: This container has the Terraform state of ../proxmox. Do not
    # destroy it.
    prevent_destroy = true

    # The container comes from an OCI image, so there is no template file. Without
    # this line, the provider forces a replacement.
    ignore_changes = [operating_system]
  }
}
