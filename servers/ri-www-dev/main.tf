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

module "deploy-devs" {
  source      = "../../modules/deploy-environment"
  repo        = "ri-www"
  environment = "dev"
  slots       = { dev1 = 8080, dev2 = 8081, dev3 = 8082, dev4 = 8083 }
  host        = module.nixos.connection
}

module "deploy-staging" {
  source      = "../../modules/deploy-environment"
  repo        = "ri-www"
  environment = "staging"
  slots       = { staging = 8080 }
  host        = module.nixos.connection
}
