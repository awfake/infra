# Lets an app repository deploy to a VM: gives the repo's GitHub environment the VM's address and its
# deploy key. deploy-app.yml reads them, so the app deploys over SSH from its own workflow run.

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
