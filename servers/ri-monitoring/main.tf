module "vm" {
  source   = "../../modules/onprem-vm"
  name     = "ri-monitoring"
  template = "nixos-onprem"
  cores    = 1
  memory   = 2048
  disk     = 20
}

module "dns" {
  source  = "../../modules/netbird-dns"
  host    = module.vm.connection.netbird_ip
  domains = ["grafana.awfake.internal", "metrics.awfake.internal"]
}
