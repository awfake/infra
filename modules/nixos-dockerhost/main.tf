# What a NixOS Docker host (templates/nixos/dockerhost-rootless.nix) needs for its slots: app
# repositories can deploy to them, and NetBird peers can resolve their domains.

variable "host" {
  description = "The VM module's `connection` output."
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
  description = <<-EOT
    The server's slots.json: the compose projects this VM runs, by name. What is not a slot does not
    run. Each has a domain, where the VM's reverse proxy serves the app (the server's configuration.nix
    reads it too), and what modules/nixos-dockerhost-slot takes.
  EOT
  type        = any

  validation {
    condition     = length(distinct([for slot in var.slots : slot.port])) == length(var.slots)
    error_message = "Each slot needs its own port."
  }
}

module "slot" {
  source   = "../nixos-dockerhost-slot"
  for_each = var.slots
  name     = each.key
  host     = var.host
  slot     = each.value
}

module "dns" {
  source  = "../netbird-dns"
  vm      = { connection = var.host }
  domains = [for slot in var.slots : slot.domain]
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

# Delete Docker data from the VM on destroy.
resource "terraform_data" "docker_data_wipe" {
  input = { host = var.host.host, user = var.host.user }
  # `private_key` is not an `input`, because `input` is visible in logs on destroy.
  triggers_replace = [var.host.private_key]

  connection {
    type        = "ssh"
    host        = self.input.host
    user        = self.input.user
    private_key = self.triggers_replace[0]
    timeout     = "30s"
  }

  provisioner "remote-exec" {
    when       = destroy
    on_failure = continue # Might fail if we're destroying the entire VM, not just the dockerhost service.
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

removed {
  from = terraform_data.docker_data

  lifecycle {
    destroy = false
  }
}
