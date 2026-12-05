terraform {
  # 1.10+ for the S3 backend's use_lockfile.
  required_version = ">= 1.10"

  # The state is in the S3 gateway on jd-s3-01 (LXC 107). ../bootstrap manages
  # that container: see ../bootstrap/README.md.
  backend "s3" {
    bucket = "tfstate"
    endpoints = {
      s3 = "http://jd-s3-01.linds.com.au:9000"
    }
    key = "linds.tfstate"

    # versitygw accepts a signature only for its own region.
    region = "us-east-1"
    # The lock is the object linds.tfstate.tflock.
    use_lockfile = true

    skip_credentials_validation = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    use_path_style              = true
  }

  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "~> 0.125.0"
    }
    talos = {
      source  = "siderolabs/talos"
      version = "~> 0.12.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.2"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
    null = {
      source  = "hashicorp/null"
      version = "~> 3.3"
    }
  }
}
