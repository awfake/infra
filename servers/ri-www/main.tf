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

module "deploy" {
  source      = "../../modules/deploy-environment"
  repo        = "ri-www"
  environment = "prod"
  slots       = { prod = 8080 }
  host        = module.nixos.connection
}
