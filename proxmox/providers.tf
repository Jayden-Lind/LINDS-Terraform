locals {
  # Use the API token if there is one. If not, use the user name and the password.
  use_api_token = var.proxmox_api_token != null && var.proxmox_api_token != ""
}

# The certificates of the two hosts are from the internal CA. The computer that
# runs Terraform must trust it (deploy/README.md, "Install").
provider "proxmox" {
  endpoint  = var.proxmox_endpoint
  api_token = local.use_api_token ? var.proxmox_api_token : null
  username  = local.use_api_token ? null : var.proxmox_username
  password  = local.use_api_token ? null : var.proxmox_password
  tmp_dir   = "/var/tmp"

  # SSH uploads the snippets and writes the NFS exports.
  ssh {
    username    = var.proxmox_ssh_username
    password    = var.proxmox_ssh_private_key != null ? null : var.proxmox_ssh_password
    private_key = var.proxmox_ssh_private_key

    node {
      name    = local.nodes.jd.name
      address = local.nodes.jd.address
    }
  }
}

provider "proxmox" {
  alias     = "linds"
  endpoint  = var.proxmox_linds_endpoint
  api_token = local.use_api_token ? var.proxmox_api_token : null
  username  = local.use_api_token ? null : var.proxmox_username
  password  = local.use_api_token ? null : var.proxmox_password
  tmp_dir   = "/var/tmp"

  ssh {
    username    = var.proxmox_ssh_username
    password    = var.proxmox_ssh_private_key != null ? null : var.proxmox_ssh_password
    private_key = var.proxmox_ssh_private_key

    node {
      name    = local.nodes.linds.name
      address = local.nodes.linds.address
    }
  }
}

provider "helm" {
  kubernetes = {
    host                   = talos_cluster_kubeconfig.this.kubernetes_client_configuration.host
    client_certificate     = base64decode(talos_cluster_kubeconfig.this.kubernetes_client_configuration.client_certificate)
    client_key             = base64decode(talos_cluster_kubeconfig.this.kubernetes_client_configuration.client_key)
    cluster_ca_certificate = base64decode(talos_cluster_kubeconfig.this.kubernetes_client_configuration.ca_certificate)
  }
}
