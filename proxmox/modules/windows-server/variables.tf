variable "name" {
  description = "VM name."
  type        = string
}

variable "vm_id" {
  description = "Proxmox VMID."
  type        = number
}

variable "node_name" {
  description = "Proxmox node to place the VM on."
  type        = string
}

variable "datastore_id" {
  description = "Proxmox datastore for the system disk and the EFI variables."
  type        = string
}

variable "template_vm_id" {
  description = "VMID of the Windows template on that node (packer/windows)."
  type        = number
}

variable "cores" {
  description = "vCPU cores."
  type        = number
}

variable "cpu_flags" {
  description = "CPU flags, in addition to -nested-virt."
  type        = list(string)
  default     = []
}

variable "affinity" {
  description = "The host CPUs that the VM can use, for example \"16-23,80-87\"."
  type        = string
}

variable "numa" {
  description = "Give the guest a NUMA topology."
  type        = bool
  default     = false
}

variable "memory" {
  description = "Dedicated memory, in MiB."
  type        = number
}

variable "disk_size" {
  description = "Size of the system disk of a new VM, in GB. A change does nothing on a VM that exists."
  type        = number
}

variable "network_queues" {
  description = "Queues of the virtio NIC."
  type        = number
}

variable "vlan_id" {
  description = "VLAN tag of the NIC. Without it, the NIC is untagged."
  type        = number
  default     = null
}

variable "startup" {
  description = "Start order on the host, and the seconds to wait after this VM."
  type = object({
    order    = number
    up_delay = number
  })
}

variable "protection" {
  description = "Proxmox refuses to remove the VM or a disk of it. Set it on a VM that owns a data disk."
  type        = bool
  default     = false
}
