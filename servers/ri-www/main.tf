module "vm" {
  source   = "../../modules/onprem-vm"
  name     = "ri-www"
  template = "nixos-onprem"
  cores    = 1
  memory   = 2048
  disk     = 10
}

module "nixos" {
  source = "../../modules/nixos"
  vm     = module.vm
}

module "dns" {
  source = "../../modules/netbird-dns"
  vm     = module.vm
  domains = [
    "ri-www.awfake.internal",
  ]
}
