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

locals {
  slots = jsondecode(file("${path.module}/slots.json"))
}

module "deploy" {
  source = "../../modules/nixos-dockerhost-slot"
  host   = module.nixos.connection
  slots  = local.slots
}

module "dns" {
  source  = "../../modules/netbird-dns"
  vm      = module.vm
  domains = [for slot in local.slots : slot.domain]
}

moved {
  from = module.nixos.module.deploy[0]
  to   = module.deploy
}
