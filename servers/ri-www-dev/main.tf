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

# The staging environment stays the same one in GitHub. Without these, tofu deletes it while it
# creates it again, and the new secret and variables fail with 404.
moved {
  from = module.deploy-staging.github_repository_environment.this
  to   = module.nixos.module.deploy[0].github_repository_environment.this["staging"]
}

moved {
  from = module.deploy-staging.github_actions_environment_secret.key
  to   = module.nixos.module.deploy[0].github_actions_environment_secret.key["staging"]
}

moved {
  from = module.deploy-staging.github_actions_environment_variable.target
  to   = module.nixos.module.deploy[0].github_actions_environment_variable.target["staging"]
}
