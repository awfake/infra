module "vm" {
  source   = "../../modules/onprem-vm"
  name     = "ri-www-dev"
  template = "nixos-onprem"
  cores    = 1
  memory   = 1536
  disk     = 20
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
  from = module.deploy.github_repository_environment.this["dev1"]
  to   = module.dockerhost.module.slot["dev1"].github_repository_environment.this
}

moved {
  from = module.deploy.github_actions_environment_secret.key["dev1"]
  to   = module.dockerhost.module.slot["dev1"].github_actions_environment_secret.key
}

moved {
  from = module.deploy.github_actions_environment_variable.target["dev1"]
  to   = module.dockerhost.module.slot["dev1"].github_actions_environment_variable.target
}

moved {
  from = module.deploy.github_actions_environment_variable.host_key["dev1"]
  to   = module.dockerhost.module.slot["dev1"].github_actions_environment_variable.host_key
}

moved {
  from = module.deploy.github_actions_environment_variable.slot["dev1"]
  to   = module.dockerhost.module.slot["dev1"].github_actions_environment_variable.slot
}

moved {
  from = module.deploy.github_actions_environment_variable.port["dev1"]
  to   = module.dockerhost.module.slot["dev1"].github_actions_environment_variable.port
}

moved {
  from = module.deploy.github_repository_environment.this["staging"]
  to   = module.dockerhost.module.slot["staging"].github_repository_environment.this
}

moved {
  from = module.deploy.github_actions_environment_secret.key["staging"]
  to   = module.dockerhost.module.slot["staging"].github_actions_environment_secret.key
}

moved {
  from = module.deploy.github_actions_environment_variable.target["staging"]
  to   = module.dockerhost.module.slot["staging"].github_actions_environment_variable.target
}

moved {
  from = module.deploy.github_actions_environment_variable.host_key["staging"]
  to   = module.dockerhost.module.slot["staging"].github_actions_environment_variable.host_key
}

moved {
  from = module.deploy.github_actions_environment_variable.slot["staging"]
  to   = module.dockerhost.module.slot["staging"].github_actions_environment_variable.slot
}

moved {
  from = module.deploy.github_actions_environment_variable.port["staging"]
  to   = module.dockerhost.module.slot["staging"].github_actions_environment_variable.port
}

moved {
  from = module.dns
  to   = module.dockerhost.module.dns
}

moved {
  from = module.nixos
  to   = module.vm.module.nixos[0]
}
