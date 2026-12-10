# Settings of our on-premise Proxmox hypervisor.

output "node" {
  value = "pve"
}

output "datastore" {
  value = "local-zfs"
}

# Template images are uploaded here. The storage must allow the "Import" content type.
output "import_datastore" {
  value = "local"
}

output "bridge" {
  value = "vmbr0"
}

output "prefix" {
  value = 24
}

output "gateway" {
  value = "192.168.1.1"
}

output "dns" {
  value = ["192.168.1.1"]
}
