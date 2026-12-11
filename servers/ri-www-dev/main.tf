# module "vm" {
#   source   = "../../modules/onprem-vm"
#   name     = "ri-www-dev"
#   template = "nixos-onprem"
#   cores    = 1
#   memory   = 4096
#   disk     = 20
# }

# module "nixos" {
#   source = "../../modules/nixos"
#   vm     = module.vm
# }

# module "deploy" {
#   source      = "../../modules/deploy-environment"
#   repo        = "ri-www"
#   environment = "dev"
#   slots       = { ri-www = 8080 }
#   host        = module.nixos.connection
# }
