module "vm" {
  source   = "../../modules/onprem-vm"
  name     = "ri-www"
  template = "nixos-onprem"
  cores    = 1
  memory   = 2048
  disk     = 10
}

module "dockerhost" {
  source = "../../modules/nixos-dockerhost"
  host   = module.vm.connection
  slots  = jsondecode(file("${path.module}/slots.json"))
}

moved {
  from = module.deploy
  to   = module.dockerhost.module.slot
}

moved {
  from = module.dns
  to   = module.dockerhost.module.dns
}

moved {
  from = module.nixos
  to   = module.vm.module.nixos[0]
}
