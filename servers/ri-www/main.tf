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

# The prod environment stays the same one in GitHub. Without these, tofu deletes it while it creates
# it again, and the new secret and variables fail with 404.
moved {
  from = module.deploy.github_repository_environment.this
  to   = module.nixos.module.deploy[0].github_repository_environment.this["prod"]
}

moved {
  from = module.deploy.github_actions_environment_secret.key
  to   = module.nixos.module.deploy[0].github_actions_environment_secret.key["prod"]
}

moved {
  from = module.deploy.github_actions_environment_variable.target
  to   = module.nixos.module.deploy[0].github_actions_environment_variable.target["prod"]
}
