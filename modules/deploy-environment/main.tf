# Lets an app repository deploy to the slots of a VM: gives the repo's GitHub environment the VM's
# address, its deploy key and the slots. deploy-app.yml reads them, so the app deploys over SSH from
# its own workflow run. A slot is one compose project; what is not a slot here does not run.

terraform {
  required_providers {
    github = {
      source  = "integrations/github"
      version = "6.13.0"
    }
  }
}

variable "repo" {
  description = "The app repository's name, without the owner."
  type        = string
}

variable "environment" {
  description = "GitHub environment of the app repo: dev, prod, ... Apps pass it to deploy-app.yml."
  type        = string
}

variable "host" {
  description = "The `connection` output of the nixos module."
  sensitive   = true
  type = object({
    id          = string
    host        = string
    user        = string
    private_key = string
  })
}

variable "slots" {
  description = "The compose projects the app may run on the VM, each with its host port: { <slot> = <port> }."
  type        = map(number)

  validation {
    condition     = alltrue([for s in keys(var.slots) : can(regex("^[a-z0-9][a-z0-9_-]*$", s))])
    error_message = "Slot names may only have a-z, 0-9, _ and -."
  }
}

variable "protected" {
  description = "Let only protected branches of the app repo deploy here."
  type        = bool
  default     = false
}

resource "github_repository_environment" "this" {
  repository  = var.repo
  environment = var.environment

  dynamic "deployment_branch_policy" {
    for_each = var.protected ? [1] : []
    content {
      protected_branches     = true
      custom_branch_policies = false
    }
  }
}

resource "github_actions_environment_secret" "key" {
  repository  = var.repo
  environment = github_repository_environment.this.environment
  secret_name = "DEPLOY_SSH_KEY"
  value       = var.host.private_key
}

resource "github_actions_environment_variable" "target" {
  repository    = var.repo
  environment   = github_repository_environment.this.environment
  variable_name = "DEPLOY_TARGET"
  value         = nonsensitive("${var.host.user}@${var.host.host}")
}

resource "github_actions_environment_variable" "slots" {
  repository    = var.repo
  environment   = github_repository_environment.this.environment
  variable_name = "DEPLOY_SLOTS"
  value         = jsonencode(var.slots)
}

# Stops every compose project on the VM that is not a slot: a removed slot, or one deployed around
# deploy-app.yml. Runs when the slots change, rather than as a destroy provisioner of each slot: that
# one would need the connection in the state, and would stop the app whenever the connection changes.
resource "terraform_data" "stop_other_projects" {
  triggers_replace = [keys(var.slots), var.host.id]

  connection {
    type        = "ssh"
    host        = var.host.host
    user        = var.host.user
    private_key = var.host.private_key
  }

  provisioner "remote-exec" {
    inline = [<<-EOT
      set -e
      # The user runs its own rootless Docker; non-login SSH sessions don't get DOCKER_HOST set.
      export DOCKER_HOST=unix:///run/user/$(id -u)/docker.sock
      for project in $(docker compose ls -aq); do
        case ' ${join(" ", keys(var.slots))} ' in *" $project "*) continue ;; esac
        docker compose -p "$project" down
        rm -rf "$HOME/compose/$project"
      done
    EOT
    ]
  }
}
