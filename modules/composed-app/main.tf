# Deploys one Docker Compose project, a "slot", to a VM over SSH. Several slots can share one VM:
# each has its own directory, compose project name and host port.
#
# What runs in a slot is recorded by the deploy workflow in servers/<server>/deploys/<slot>/:
# deploy.json (repo, compose, ref) and the compose file itself. A slot nothing was deployed to runs
# nothing.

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
  slot        = "${path.root}/deploys/${var.name}"
  deploy      = fileexists("${local.slot}/deploy.json") ? jsondecode(file("${local.slot}/deploy.json")) : null
  ref         = try(local.deploy.ref, "")
  compose_yml = try(file("${local.slot}/compose.yml"), "")
  # A slot given to another repo stays empty until that repo deploys to it.
  deployed = try(local.deploy.repo == var.repo, false)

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
resource "terraform_data" "project" {
  count = local.deployed ? 1 : 0

  input = {
    connection = var.host
    down       = "${local.compose} down"
  }

  provisioner "remote-exec" {
    when   = destroy
    inline = [self.input.down]
    connection {
      type        = self.input.connection.type
      host        = self.input.connection.host
      user        = self.input.connection.user
      private_key = self.input.connection.private_key
    }
  }
}

resource "terraform_data" "deploy" {
  count            = local.deployed ? 1 : 0
  triggers_replace = [local.ref, sha256(local.compose_yml), var.port, var.host.id]
  depends_on       = [terraform_data.project]

  connection {
    type        = var.host.type
    host        = var.host.host
    user        = var.host.user
    private_key = var.host.private_key
  }

  # A step of its own: tofu hides the output of any step that contains a sensitive value.
  provisioner "remote-exec" {
    inline = [
      "mkdir -p -m 700 ${local.auth_dir}",
      "cat > ${local.auth_dir}/config.json <<'AUTHS_EOF'\n${local.auths}\nAUTHS_EOF",
    ]
  }

  provisioner "remote-exec" {
    # Restarts after the deploy use the images already pulled, so they need no login. Images of
    # earlier deploys are deleted: rootless Docker has no automatic cleanup.
    inline = [
      "set -e",
      "trap 'rm -rf ${local.auth_dir}' EXIT",
      "mkdir -p ${local.dir}",
      "cat > ${local.dir}/compose.yml <<'COMPOSE_EOF'\n${local.compose_yml}\nCOMPOSE_EOF",
      "DOCKER_CONFIG=${local.auth_dir} ${local.compose} up -d --remove-orphans",
      "${local.docker} image prune -af",
    ]
  }
}
