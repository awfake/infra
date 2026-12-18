# Lets an app repository deploy to one slot of a VM. A slot is one compose project on the VM and one
# GitHub environment of its app repo, <server>-<slot>, which gets the VM's hostname, its host key and
# the slot's deploy key.
# deploy-app.yml reads them, so the app deploys over SSH from its own workflow run.

terraform {
  required_providers {
    github = {
      source  = "integrations/github"
      version = "6.13.0"
    }
    tls = {
      source = "hashicorp/tls"
    }
  }
}

variable "host" {
  description = "The VM module's `connection` output."
  sensitive   = true
  type = object({
    user     = string
    host_key = string
    hostname = string
  })
}

variable "name" {
  description = "The slot's name: its compose project on the VM."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9_-]*$", var.name))
    error_message = "Slot names may only have a-z, 0-9, _ and -."
  }
}

variable "slot" {
  description = "One entry of the server's slots.json."
  type = object({
    # The app repository's name, without the owner.
    repo = string
    # Host port of the app. Its compose.yml publishes it as $${PORT}.
    port = number
    # Let only branches and tags of the app repo that match one of these patterns deploy here, for
    # example ["main"] and ["v*"]. With neither, any ref can deploy.
    branches = optional(list(string), [])
    tags     = optional(list(string), [])
    # GitHub logins. If set, each deploy waits until one of them approves it.
    reviewers = optional(list(string), [])
  })

  validation {
    condition     = var.slot.port >= 1024 && var.slot.port <= 65535
    error_message = "Rootless Docker cannot use ports below 1024."
  }
}

locals {
  # The server directory is the tofu root. It starts the name of each environment, so servers cannot
  # share one.
  server = basename(abspath(path.root))

  # GitHub lets a ref deploy if it matches any one of these.
  patterns = merge(
    { for p in var.slot.branches : "branch:${p}" => { branch = p, tag = null } },
    { for p in var.slot.tags : "tag:${p}" => { branch = null, tag = p } },
  )
}

data "github_user" "reviewer" {
  for_each = toset(var.slot.reviewers)
  username = each.key
}

resource "github_repository_environment" "this" {
  repository  = var.slot.repo
  environment = "${local.server}-${var.name}"

  dynamic "reviewers" {
    for_each = length(var.slot.reviewers) > 0 ? [1] : []
    content {
      users = [for login in var.slot.reviewers : data.github_user.reviewer[login].id]
    }
  }

  # Without the policies below, this lets nothing deploy.
  dynamic "deployment_branch_policy" {
    for_each = length(local.patterns) > 0 ? [1] : []
    content {
      protected_branches     = false
      custom_branch_policies = true
    }
  }
}

resource "github_repository_environment_deployment_policy" "this" {
  for_each       = local.patterns
  repository     = var.slot.repo
  environment    = github_repository_environment.this.environment
  branch_pattern = each.value.branch
  tag_pattern    = each.value.tag
}

# A key per slot, so that an app repo can deploy to its own slots only.
resource "tls_private_key" "deploy" {
  algorithm = "ED25519"
}

resource "github_actions_environment_secret" "key" {
  repository  = var.slot.repo
  environment = github_repository_environment.this.environment
  secret_name = "DEPLOY_SSH_KEY"
  value       = tls_private_key.deploy.private_key_openssh
}

resource "github_actions_environment_variable" "target" {
  repository    = var.slot.repo
  environment   = github_repository_environment.this.environment
  variable_name = "DEPLOY_TARGET"
  value         = nonsensitive("${var.host.user}@${var.host.hostname}")
}

resource "github_actions_environment_variable" "host_key" {
  repository    = var.slot.repo
  environment   = github_repository_environment.this.environment
  variable_name = "DEPLOY_HOST_KEY"
  value         = nonsensitive(var.host.host_key)
}

# The key's line in the VM's authorized_keys. sshd runs this command whatever the client asks for, so
# the slot and the port are not the client's to choose.
output "authorized_key" {
  value = "command=\"/run/current-system/sw/bin/dockerhost-deploy-agent ${var.name} ${var.slot.port}\",restrict ${trimspace(tls_private_key.deploy.public_key_openssh)}"
}
