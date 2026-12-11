module "vm" {
  source   = "../../modules/onprem-vm"
  name     = "ri-www-dev"
  template = "nixos-onprem"
  cores    = 1
  memory   = 4096
  disk     = 20
}

module "nixos" {
  source = "../../modules/nixos"
  vm     = module.vm
}

module "app" {
  source   = "../../modules/composed-app"
  for_each = jsondecode(file("${path.module}/slots.json"))
  name     = each.key
  repo     = each.value.repo
  port     = each.value.port
  host     = module.nixos.connection
}
