terraform {
  required_version = ">= 1.9"

  # Local state, on purpose. This module manages the container that has the
  # state of ../proxmox, so its own state cannot be in that container.
  # The state file is not in git. If it is lost, a plan imports the running
  # container again (imports.tf).

  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "~> 0.125.0"
    }
  }
}
