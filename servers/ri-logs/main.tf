module "vm" {
  source   = "../../modules/onprem-vm"
  name     = "ri-logs"
  template = "nixos-onprem"
  cores    = 1
  memory   = 1024
  disk     = 30
}

module "dns" {
  source  = "../../modules/netbird-dns"
  host    = module.vm.connection.netbird_ip
  domains = ["logs.awfake.internal"]
}
