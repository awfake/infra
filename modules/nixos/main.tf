# Switches a NixOS VM to its template plus the server's configuration.nix. Images hold only the bare
# system, so one image per provider serves every server. Runs again whenever the system changes, so
# tofu keeps every VM on the current configuration.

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
      type        = string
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
  program = [
    "nix", "--extra-experimental-features", "nix-command flakes",
    "eval", "--json", "${local.flake}#lib", "--apply",
    "lib: let t = (lib.serverSystem \"${var.vm.template}\" \"${local.server}\").config.system.build.toplevel; in { path = t.outPath; drv = t.drvPath; }",
  ]

  lifecycle {
    precondition {
      condition     = fileexists("${path.root}/configuration.nix")
      error_message = "A server on a NixOS template needs a configuration.nix."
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
