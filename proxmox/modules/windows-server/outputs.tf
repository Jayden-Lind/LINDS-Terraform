output "name" {
  description = "VM name."
  value       = proxmox_virtual_environment_vm.this.name
}

output "vm_id" {
  description = "Proxmox VMID."
  value       = proxmox_virtual_environment_vm.this.vm_id
}

output "addresses" {
  description = "IPv4 addresses that the guest reports through the agent."
  value = [
    for address in flatten(proxmox_virtual_environment_vm.this.ipv4_addresses) : address
    if !startswith(address, "127.") && !startswith(address, "169.254.")
  ]
}
