# Switches a NixOS VM to its server's system: the flake's nixosConfigurations.<server>, from the
# server's configuration.nix. Images hold only the bare system, so one image per provider serves every
# server. Runs again whenever the system changes, so tofu keeps every VM on the current configuration.

terraform {
  required_providers {
    external = {
      source = "hashicorp/external"
    }
    netbird = {
      source  = "netbirdio/netbird"
      version = "0.0.11"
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
  # The VM's own name, apart from its apps' domains. Unlike the peer name, it stays the same when the VM
  # is replaced, so servers/ri-monitoring can know it in advance.
  hostname = "${local.server}.vm.awfake.internal"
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

# The VM joins NetBird (templates/nixos/bare.nix) with a key of its own, which works once only, so
# a replaced VM needs a new one.
resource "terraform_data" "vm" {
  input = var.vm.connection.id
}

locals {
  # Unique per VM, unlike the hostname, so that tofu can find the peer that this VM made, even while the
  # peer of the VM it replaces still exists.
  peer_name = "${local.server}-${replace(var.vm.connection.id, "/[^a-z0-9-]/", "-")}"
}

data "netbird_group" "servers" {
  name = "servers"
}

resource "netbird_setup_key" "this" {
  name        = local.server
  type        = "one-off"
  auto_groups = [data.netbird_group.servers.id]

  lifecycle {
    replace_triggered_by = [terraform_data.vm]
  }
}

resource "terraform_data" "netbird_join" {
  triggers_replace = [netbird_setup_key.this.id]

  # NB_MANAGEMENT_URL is the NetBird provider's, from CI; unset means NetBird's cloud.
  provisioner "local-exec" {
    environment = {
      HOST     = nonsensitive(var.vm.connection.host)
      HOST_KEY = trimspace(tls_private_key.host.public_key_openssh)
      KEY      = netbird_setup_key.this.key
      NAME     = local.peer_name
    }
    # Checks the host key: whoever takes this connection gets a key into the "servers" group.
    command = <<-EOT
      known_hosts=$(mktemp) && trap 'rm -f "$known_hosts"' EXIT
      echo "$HOST $HOST_KEY" >"$known_hosts"
      printf '%s\n' "$KEY" "$NAME" "$${NB_MANAGEMENT_URL:-}" | ssh -o StrictHostKeyChecking=yes -o UserKnownHostsFile="$known_hosts" -o LogLevel=ERROR "root@$HOST" '
        set -e
        read -r key && read -r name && read -r url
        umask 077 && mkdir -p /var/lib/netbird-join && cd /var/lib/netbird-join
        printf "%s" "$key" >setup-key
        echo "NB_HOSTNAME=$name" >env
        [ -z "$url" ] || echo "NB_MANAGEMENT_URL=$url" >>env
        systemctl restart netbird-login.service'
    EOT
  }

  depends_on = [terraform_data.host_key]
}

data "netbird_peer" "this" {
  name       = local.peer_name
  depends_on = [terraform_data.netbird_join]
}

# Owning the peer deletes it from NetBird along with its VM, or when the VM is replaced.
resource "netbird_peer" "this" {
  id = data.netbird_peer.this.id

  # A new id is an in-place update to the provider, which would leave the old peer in NetBird.
  lifecycle {
    replace_triggered_by = [terraform_data.vm]
  }
}

module "dns" {
  source  = "../netbird-dns"
  host    = netbird_peer.this.ip
  domains = [local.hostname]
}

# For what must wait until the VM runs its system and has its host key, like app deploys.
output "connection" {
  sensitive = true
  value = merge(var.vm.connection, {
    host_key   = trimspace(tls_private_key.host.public_key_openssh)
    netbird_ip = netbird_peer.this.ip
    hostname   = local.hostname
  })
  depends_on = [terraform_data.host_key, module.dns]
}
