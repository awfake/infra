# Lets app repositories deploy to the slots of a VM. A slot is one compose project on the VM and one
# GitHub environment of its app repo, <server>-<slot>, which gets the VM's address, its host key, its
# deploy key and the slot's name and port.
# deploy-app.yml reads them, so the app deploys over SSH from its own workflow run. What is not a slot
# does not run.

terraform {
  required_providers {
    github = {
      source  = "integrations/github"
      version = "6.13.0"
    }
  }
}

variable "host" {
  description = "The NixOS module's `connection` output."
  sensitive   = true
  type = object({
    id          = string
    host        = string
    user        = string
    private_key = string
    host_key    = string
  })
}

variable "slots" {
  description = "The compose projects this VM runs, by name: the server's slots.json."
  type = map(object({
    # The app repository's name, without the owner.
    repo = string
    # Host port of the app. Its compose.yml publishes it as $${PORT}.
    port = number
    # Let only tags of the app repo that match this pattern deploy here, for example v*.
    tags = optional(string)
    # Where the VM's reverse proxy serves the app. Read by the server's main.tf and configuration.nix.
    domain = string
    # GitHub logins. If set, each deploy waits until one of them approves it.
    reviewers = optional(list(string), [])
  }))

  validation {
    condition     = alltrue([for s in keys(var.slots) : can(regex("^[a-z0-9][a-z0-9_-]*$", s))])
    error_message = "Slot names may only have a-z, 0-9, _ and -."
  }

  validation {
    condition     = length(distinct([for s in var.slots : s.port])) == length(var.slots)
    error_message = "Each slot needs its own port."
  }

  validation {
    condition     = alltrue([for s in var.slots : s.port >= 1024 && s.port <= 65535])
    error_message = "Rootless Docker cannot use ports below 1024."
  }
}

locals {
  # The server directory is the tofu root. It starts the name of each environment, so servers cannot
  # share one.
  server = basename(abspath(path.root))
}

data "github_user" "reviewer" {
  for_each = toset(flatten([for slot in var.slots : slot.reviewers]))
  username = each.key
}

resource "github_repository_environment" "this" {
  for_each    = var.slots
  repository  = each.value.repo
  environment = "${local.server}-${each.key}"

  dynamic "reviewers" {
    for_each = length(each.value.reviewers) > 0 ? [1] : []
    content {
      users = [for login in each.value.reviewers : data.github_user.reviewer[login].id]
    }
  }

  # Without the policy below, this lets nothing deploy.
  dynamic "deployment_branch_policy" {
    for_each = each.value.tags != null ? [1] : []
    content {
      protected_branches     = false
      custom_branch_policies = true
    }
  }
}

resource "github_repository_environment_deployment_policy" "tags" {
  for_each    = { for name, slot in var.slots : name => slot if slot.tags != null }
  repository  = each.value.repo
  environment = github_repository_environment.this[each.key].environment
  tag_pattern = each.value.tags
}

resource "github_actions_environment_secret" "key" {
  for_each    = var.slots
  repository  = each.value.repo
  environment = github_repository_environment.this[each.key].environment
  secret_name = "DEPLOY_SSH_KEY"
  value       = var.host.private_key
}

resource "github_actions_environment_variable" "target" {
  for_each      = var.slots
  repository    = each.value.repo
  environment   = github_repository_environment.this[each.key].environment
  variable_name = "DEPLOY_TARGET"
  value         = nonsensitive("${var.host.user}@${var.host.host}")
}

resource "github_actions_environment_variable" "host_key" {
  for_each      = var.slots
  repository    = each.value.repo
  environment   = github_repository_environment.this[each.key].environment
  variable_name = "DEPLOY_HOST_KEY"
  value         = nonsensitive(var.host.host_key)
}

resource "github_actions_environment_variable" "slot" {
  for_each      = var.slots
  repository    = each.value.repo
  environment   = github_repository_environment.this[each.key].environment
  variable_name = "DEPLOY_SLOT"
  value         = each.key
}

resource "github_actions_environment_variable" "port" {
  for_each      = var.slots
  repository    = each.value.repo
  environment   = github_repository_environment.this[each.key].environment
  variable_name = "DEPLOY_PORT"
  value         = each.value.port
}

# Removes every compose project on the VM that is not a slot, with its volumes: a removed slot, or one
# deployed around deploy-app.yml. Runs when the slots change, rather than as a destroy provisioner of
# each slot: that one would also run when a slot's resource is only replaced.
resource "terraform_data" "remove_other_projects" {
  triggers_replace = [keys(var.slots), var.host.id]

  connection {
    type        = "ssh"
    host        = var.host.host
    user        = var.host.user
    private_key = var.host.private_key
    host_key    = var.host.host_key
    timeout     = "30s"
  }

  provisioner "remote-exec" {
    inline = [<<-EOT
      set -e
      # The user runs its own rootless Docker; non-login SSH sessions don't get DOCKER_HOST set.
      export DOCKER_HOST=unix:///run/user/$(id -u)/docker.sock
      for project in $(docker compose ls -aq); do
        case ' ${join(" ", keys(var.slots))} ' in *" $project "*) continue ;; esac
        docker compose -p "$project" down -v
        rm -rf "$HOME/compose/$project"
      done
    EOT
    ]
  }
}

# Empties the user's Docker when the server stops being a Docker host: NixOS removes Docker then, but
# not what it ran or stored. Tofu destroys this before it switches the VM, so Docker still runs.
resource "terraform_data" "docker_data" {
  # A destroy provisioner can only read its own resource.
  input = var.host

  connection {
    type        = "ssh"
    host        = self.input.host
    user        = self.input.user
    private_key = self.input.private_key
    timeout     = "30s"
  }

  provisioner "remote-exec" {
    when = destroy
    # The VM may be gone already, or about to go with its server.
    on_failure = continue
    inline = [<<-EOT
      set -e
      export DOCKER_HOST=unix:///run/user/$(id -u)/docker.sock
      docker ps -aq | xargs -r docker rm -f
      docker volume prune -af
      docker system prune -af
      rm -rf "$HOME/compose"
    EOT
    ]
  }
}
