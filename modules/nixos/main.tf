# Switches a NixOS VM to its server's system: the flake's nixosConfigurations.<server>, from the
# server's configuration.nix. Images hold only the bare system, so one image per provider serves every
# server. Runs again whenever the system changes, so tofu keeps every VM on the current configuration.

terraform {
  required_providers {
    external = {
      source = "hashicorp/external"
    }
  }
}

variable "vm" {
  description = "The VM module's outputs."
  type = object({
    template = string
    connection = object({
      id          = string
      host        = string
      user        = string
      private_key = string
    })
  })
}

locals {
  flake = abspath("${path.module}/../..")
  # The server directory is the tofu root.
  server = basename(abspath(path.root))
}

# Evaluation gives the system's store path without building it, so a plan shows which VMs get a new
# system.
data "external" "system" {
  program = ["${path.module}/system.sh"]
  query = {
    flake  = local.flake
    server = local.server
  }

  lifecycle {
    # The VM's image and its system must be for the same provider.
    precondition {
      condition     = strcontains(file("${path.root}/configuration.nix"), "templates/${var.vm.template}/configuration.nix")
      error_message = "The server's configuration.nix must import templates/${var.vm.template}/configuration.nix."
    }
  }
}

resource "terraform_data" "switch" {
  triggers_replace = [data.external.system.result.path, var.vm.connection.id]

  provisioner "local-exec" {
    environment = {
      HOST   = nonsensitive(var.vm.connection.host)
      SYSTEM = data.external.system.result.path
      DRV    = data.external.system.result.drv
    }
    command = "${path.module}/switch.sh"
  }
}

# The VM's connection, available only once it runs its system, so apps deploy after that.
output "connection" {
  sensitive  = true
  value      = var.vm.connection
  depends_on = [terraform_data.switch]
}
