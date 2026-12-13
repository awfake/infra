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
  from = module.deploy.terraform_data.remove_other_projects
  to   = module.dockerhost.terraform_data.remove_other_projects
}

moved {
  from = module.deploy.terraform_data.docker_data
  to   = module.dockerhost.terraform_data.docker_data
}

moved {
  from = module.deploy.github_repository_environment.this["prod"]
  to   = module.dockerhost.module.slot["prod"].github_repository_environment.this
}

moved {
  from = module.deploy.github_actions_environment_secret.key["prod"]
  to   = module.dockerhost.module.slot["prod"].github_actions_environment_secret.key
}

moved {
  from = module.deploy.github_actions_environment_variable.target["prod"]
  to   = module.dockerhost.module.slot["prod"].github_actions_environment_variable.target
}

moved {
  from = module.deploy.github_actions_environment_variable.host_key["prod"]
  to   = module.dockerhost.module.slot["prod"].github_actions_environment_variable.host_key
}

moved {
  from = module.deploy.github_actions_environment_variable.slot["prod"]
  to   = module.dockerhost.module.slot["prod"].github_actions_environment_variable.slot
}

moved {
  from = module.deploy.github_actions_environment_variable.port["prod"]
  to   = module.dockerhost.module.slot["prod"].github_actions_environment_variable.port
}

moved {
  from = module.deploy.github_repository_environment_deployment_policy.tags["prod"]
  to   = module.dockerhost.module.slot["prod"].github_repository_environment_deployment_policy.tags[0]
}

moved {
  from = module.dns
  to   = module.dockerhost.module.dns
}

moved {
  from = module.nixos
  to   = module.vm.module.nixos[0]
}
