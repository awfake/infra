module "vm" {
  source   = "../../modules/onprem-vm"
  name     = "ri-redmine"
  template = "nixos-onprem"
  cores    = 2
  memory   = 1024
  disk     = 20
}

module "dockerhost" {
  source = "../../modules/nixos-dockerhost"
  host   = module.vm.connection
  slots  = jsondecode(file("${path.module}/slots.json"))
}
