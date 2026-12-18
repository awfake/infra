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
    netbird_ip  = string
    hostname    = string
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
  host    = var.host.netbird_ip
  domains = [for slot in var.slots : slot.domain]
}

# Tofu's own key, for the provisioners below.
data "tls_public_key" "host" {
  private_key_openssh = var.host.private_key
}

locals {
  authorized_keys = concat(
    [nonsensitive(trimspace(data.tls_public_key.host.public_key_openssh))],
    [for slot in module.slot : slot.authorized_key],
  )
}

# The keys that sshd lets in as "deploy": tofu's, and each slot's, which can only run
# templates/nixos/dockerhost-deploy-agent.py. Root owns the file, so nothing that runs as "deploy" can
# add a key to it.
resource "terraform_data" "authorized_keys" {
  triggers_replace = [local.authorized_keys, var.host.id]

  provisioner "local-exec" {
    environment = {
      HOST     = nonsensitive(var.host.host)
      HOST_KEY = nonsensitive(var.host.host_key)
      KEYS     = join("\n", local.authorized_keys)
    }
    command = <<-EOT
      known_hosts=$(mktemp) && trap 'rm -f "$known_hosts"' EXIT
      echo "$HOST $HOST_KEY" >"$known_hosts"
      printf '%s\n' "$KEYS" | ssh -o StrictHostKeyChecking=yes -o UserKnownHostsFile="$known_hosts" -o LogLevel=ERROR "root@$HOST" \
        'umask 022 && cat >/etc/ssh/authorized_keys.d/deploy'
    EOT
  }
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

  # A new VM lets tofu's key in only after this.
  depends_on = [terraform_data.authorized_keys]

  provisioner "remote-exec" {
    inline = [<<-EOT
      set -e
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
      docker ps -aq | xargs -r docker rm -f
      docker volume prune -af
      docker system prune -af
      rm -rf "$HOME/compose"
    EOT
    ]
  }
}
