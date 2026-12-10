# Deploys one Docker Compose project to a VM over SSH. Several projects can share one VM: each
# has its own directory and compose project name.

variable "name" {
  description = "Compose project name. Must be unique on the VM."
  type        = string
}

variable "host" {
  description = "The `connection` output of a VM module (onprem-vm or any other VM provider)."
  sensitive   = true
  type = object({
    type        = string
    host        = string
    user        = string
    private_key = string
  })
}

variable "compose" {
  description = "Path to the compose.yml of the project."
  type        = string
}

locals {
  dir     = "/var/lib/compose/${var.name}"
  compose = "docker compose -p ${var.name} -f ${local.dir}/compose.yml"
  # The VM pulls with the registry logins of whoever runs tofu (in CI: the login that pushed the
  # image), so apps need no registry settings. Logins kept in a credential helper are not in the file.
  docker_config = try(jsondecode(file(pathexpand("~/.docker/config.json"))), {})
  auths = sensitive(jsonencode({
    auths = { for k, v in try(local.docker_config.auths, {}) : k => v if can(v.auth) }
  }))
  # /run is in memory, and the deploy deletes it after the pull, so no logins stay on the VM.
  auth_dir = "/run/compose-auth/${var.name}"
}

# Kept apart from the deploy below: a destroy provisioner there would stop the project on every deploy.
resource "terraform_data" "project" {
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
  # Images are pushed under the same tag, so every apply must pull again. `up` only recreates the
  # containers whose image or config changed.
  triggers_replace = [plantimestamp()]
  depends_on       = [terraform_data.project]

  connection {
    type        = var.host.type
    host        = var.host.host
    user        = var.host.user
    private_key = var.host.private_key
  }

  provisioner "remote-exec" {
    inline = ["mkdir -p ${local.dir}", "mkdir -p -m 700 ${local.auth_dir}"]
  }

  provisioner "file" {
    content     = local.auths
    destination = "${local.auth_dir}/config.json"
  }

  provisioner "file" {
    source      = var.compose
    destination = "${local.dir}/compose.yml"
  }

  provisioner "remote-exec" {
    # Restarts after the deploy use the images already pulled, so they need no login.
    inline = [
      "trap 'rm -rf ${local.auth_dir}' EXIT",
      "DOCKER_CONFIG=${local.auth_dir} ${local.compose} up -d --remove-orphans --pull always",
    ]
  }
}
