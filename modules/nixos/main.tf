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
  description = "The VM, from its VM module, which calls this module."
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
}

resource "terraform_data" "switch" {
  triggers_replace = [data.external.system.result.path, var.vm.connection.id]

  lifecycle {
    # The VM's image and its system must be for the same provider. Not on the data source: a
    # condition there that reads the VM delays the evaluation to apply whenever the VM changes, and
    # the plan would not show the new system.
    precondition {
      condition     = strcontains(file("${path.root}/configuration.nix"), "templates/${var.vm.template}/configuration.nix")
      error_message = "The server's configuration.nix must import templates/${var.vm.template}/configuration.nix."
    }
  }

  provisioner "local-exec" {
    environment = {
      HOST   = nonsensitive(var.vm.connection.host)
      SYSTEM = data.external.system.result.path
      DRV    = data.external.system.result.drv
    }
    command = "${path.module}/switch.sh"
  }
}

# The VM's SSH host key. Made here rather than by the VM, so that deploys can check that they talk to
# this VM. A replaced VM gets the same key again.
resource "tls_private_key" "host" {
  algorithm = "ED25519"
}

resource "terraform_data" "host_key" {
  triggers_replace = [tls_private_key.host.public_key_openssh, var.vm.connection.id]

  # The key the VM has now is not known, so this connection cannot check it.
  provisioner "local-exec" {
    environment = {
      HOST = nonsensitive(var.vm.connection.host)
      KEY  = tls_private_key.host.private_key_openssh
    }
    command = <<-EOT
      printf '%s\n' "$KEY" | ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR "root@$HOST" \
        'cd /etc/ssh && rm -f ssh_host_ed25519_key.pub && cat >ssh_host_ed25519_key && systemctl restart sshd.service'
    EOT
  }

  # The switch waits for a new VM to boot, and for cloud-init, which makes host keys of its own.
  depends_on = [terraform_data.switch]
}

# For what must wait until the VM runs its system and has its host key, like app deploys.
output "connection" {
  sensitive  = true
  value      = merge(var.vm.connection, { host_key = trimspace(tls_private_key.host.public_key_openssh) })
  depends_on = [terraform_data.host_key]
}
