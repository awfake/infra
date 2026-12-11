# Deploys one Docker Compose project, a "slot", to a VM over SSH. Several slots can share one VM:
# each has its own directory, compose project name and host port.
#
# What runs in a slot is recorded by the deploy workflow in servers/<server>/deploys.json:
# { "<slot>": { repo, compose, ref } }. A slot nothing was deployed to runs nothing. The compose file
# is pulled at apply time from the app's registry, where deploy-app.yml pushed it with oras.

variable "name" {
  description = "Slot name, which is also the compose project name. Must be unique on the VM."
  type        = string
}

variable "host" {
  description = "The `connection` output of a VM module (onprem-vm, digitalocean-vm, ...) or of nixos."
  sensitive   = true
  type = object({
    id          = string
    type        = string
    host        = string
    user        = string
    private_key = string
  })
}

variable "repo" {
  description = "The app repository, as owner/name, that deploys to this slot."
  type        = string
}

variable "port" {
  description = "Host port of the slot. The compose file publishes it as $${PORT}."
  type        = number
}

locals {
  # This module is called from servers/<server>/main.tf, the tofu root.
  deploys = fileexists("${path.root}/deploys.json") ? jsondecode(file("${path.root}/deploys.json")) : {}
  deploy  = lookup(local.deploys, var.name, null)
  ref     = try(local.deploy.ref, "")
  # A slot given to another repo stays empty until that repo deploys to it.
  deployed = try(local.deploy.repo == var.repo, false)

  # Pulled into .terraform, which git ignores.
  pull_dir    = "${abspath(path.root)}/.terraform/compose/${var.name}"
  compose_yml = "${local.pull_dir}/infra/${try(local.deploy.compose, "")}/compose.yml"

  # Paths are shell expressions, resolved on the VM: the module does not know the user's home or uid.
  # The SSH user runs its own rootless Docker; non-login SSH sessions don't get DOCKER_HOST set.
  docker = "DOCKER_HOST=unix:///run/user/$(id -u)/docker.sock docker"
  dir    = "$HOME/compose/${var.name}"
  # compose.yml picks the image with ${IMAGE_TAG} and publishes ${PORT}.
  compose = "IMAGE_TAG=${local.ref} PORT=${var.port} ${local.docker} compose -p ${var.name} -f ${local.dir}/compose.yml"
  # The user's runtime directory is in memory, and the deploy deletes this after the pull, so no
  # registry logins stay on the VM.
  auth_dir = "/run/user/$(id -u)/compose-auth/${var.name}"

  # The VM pulls with the registry logins of whoever runs tofu (in CI: the job's short-lived token),
  # so apps need no registry settings. Logins kept in a credential helper are not in the file.
  docker_config = try(jsondecode(file(pathexpand("~/.docker/config.json"))), {})
  auths = sensitive(jsonencode({
    auths = { for k, v in try(local.docker_config.auths, {}) : k => v if can(v.auth) }
  }))
}

# Kept apart from the deploy below: a destroy provisioner there would stop the project on every deploy.
# Not in input: terraform_data copies input to output, which tofu prints without hiding the key.
resource "terraform_data" "project" {
  count = local.deployed ? 1 : 0

  triggers_replace = {
    connection = var.host
    # By project name only: with the tag or port in it, every deploy would replace this and stop
    # the app first.
    down = "${local.docker} compose -p ${var.name} down"
  }

  # Falls back to input for resources created before the connection moved out of it.
  provisioner "remote-exec" {
    when   = destroy
    inline = [try(self.triggers_replace.down, self.input.down)]
    connection {
      type        = try(self.triggers_replace.connection.type, self.input.connection.type)
      host        = try(self.triggers_replace.connection.host, self.input.connection.host)
      user        = try(self.triggers_replace.connection.user, self.input.connection.user)
      private_key = try(self.triggers_replace.connection.private_key, self.input.connection.private_key)
    }
  }
}

resource "terraform_data" "deploy" {
  count            = local.deployed ? 1 : 0
  triggers_replace = [local.ref, try(local.deploy.compose, ""), var.port, var.host.id]
  depends_on       = [terraform_data.project]

  connection {
    type        = var.host.type
    host        = var.host.host
    user        = var.host.user
    private_key = var.host.private_key
  }

  # Cleared first, so a compose file left from an earlier deploy is never used.
  provisioner "local-exec" {
    environment = {
      DIR      = local.pull_dir
      ARTIFACT = "ghcr.io/${var.repo}:${local.ref}-compose"
    }
    command = "rm -rf \"$DIR\" && oras pull -o \"$DIR\" \"$ARTIFACT\""
  }

  # A step of its own: tofu hides the output of any step that contains a sensitive value.
  provisioner "remote-exec" {
    inline = [
      "mkdir -p -m 700 ${local.auth_dir}",
      "cat > ${local.auth_dir}/config.json <<'AUTHS_EOF'\n${local.auths}\nAUTHS_EOF",
      "mkdir -p ${local.dir}",
    ]
  }

  # Relative to the SSH user's home, which is local.dir's $HOME.
  provisioner "file" {
    source      = local.compose_yml
    destination = "compose/${var.name}/compose.yml"
  }

  provisioner "remote-exec" {
    # Restarts after the deploy use the images already pulled, so they need no login. Images of
    # earlier deploys are deleted: rootless Docker has no automatic cleanup.
    inline = [
      "set -e",
      "trap 'rm -rf ${local.auth_dir}' EXIT",
      "DOCKER_CONFIG=${local.auth_dir} ${local.compose} up -d --remove-orphans",
      "${local.docker} image prune -af",
    ]
  }
}
