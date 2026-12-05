# The import of the running container.
#
# NOTE: Keep this block. If terraform.tfstate is lost, a plan reads the
# container again and does not make a new one.

import {
  to = proxmox_virtual_environment_container.s3
  id = "jd-proxmox-02/107"
}

# LXC 106 (jd-minio-01) had the buckets before versitygw. Forget it, so that
# an old local state file cannot plan to destroy it.
removed {
  from = proxmox_virtual_environment_container.minio

  lifecycle {
    destroy = false
  }
}
