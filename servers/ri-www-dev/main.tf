module "vm" {
  source   = "../../modules/onprem-vm"
  name     = "ri-www-dev"
  template = "nixos-onprem"
  cores    = 1
  memory   = 1536
  disk     = 20
}

module "nixos" {
  source = "../../modules/nixos"
  vm     = module.vm
}

module "dns" {
  source = "../../modules/netbird-dns"
  vm     = module.vm
  domains = [
    "dev1.ri-www.awfake.internal",
    "dev2.ri-www.awfake.internal",
    "dev3.ri-www.awfake.internal",
    "dev4.ri-www.awfake.internal",
    "dev5.ri-www.awfake.internal",
    "staging.ri-www.awfake.internal",
  ]
}
