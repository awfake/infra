terraform {
  required_providers {
    digitalocean = {
      source  = "digitalocean/digitalocean"
      version = "2.111.0"
    }
    tls = {
      source = "hashicorp/tls"
    }
    external = {
      source = "hashicorp/external"
    }
  }
}

variable "template" {
  description = "A NixOS template for DigitalOcean, such as nixos-digitalocean."
  type        = string

  validation {
    condition     = fileexists("${path.module}/../../templates/${var.template}/configuration.nix")
    error_message = "template must be a NixOS template: a directory in templates/ with a configuration.nix."
  }
}

variable "name" {
  description = "VM name and hostname."
  type        = string
}

variable "size" {
  description = "Droplet size slug, such as s-1vcpu-2gb."
  type        = string
}

variable "ports" {
  description = "TCP ports the apps publish to the internet."
  type        = list(number)
  default     = []
}

module "site" {
  source = "../digitalocean"
}

data "digitalocean_image" "template" {
  name   = var.template
  source = "user"
}

# Only this server's state holds the private key, so the VM trusts nothing but its own deploys.
resource "tls_private_key" "deploy" {
  algorithm = "ED25519"
}

resource "digitalocean_droplet" "this" {
  name   = var.name
  region = module.site.region
  size   = var.size
  image  = data.digitalocean_image.template.id

  user_data = "#cloud-config\n${yamlencode({
    users = [{ name = "deploy", ssh_authorized_keys = [trimspace(tls_private_key.deploy.public_key_openssh)] }]
  })}"

  lifecycle {
    # A new image forces a new droplet. Running VMs get template changes through the NixOS update.
    ignore_changes = [image]
  }
}

# The VM's own firewall is off (see templates/nixos/bare.nix), so this is the only filter in front of it.
resource "digitalocean_firewall" "this" {
  name        = var.name
  droplet_ids = [digitalocean_droplet.this.id]

  dynamic "inbound_rule" {
    # SSH is open to the internet: GitHub runners have no fixed IPs. sshd accepts keys only.
    for_each = concat([22], var.ports)
    content {
      protocol         = "tcp"
      port_range       = tostring(inbound_rule.value)
      source_addresses = ["0.0.0.0/0", "::/0"]
    }
  }

  dynamic "outbound_rule" {
    for_each = ["tcp", "udp", "icmp"]
    content {
      protocol              = outbound_rule.value
      port_range            = outbound_rule.value == "icmp" ? null : "all"
      destination_addresses = ["0.0.0.0/0", "::/0"]
    }
  }
}

# Powers the droplet ON if it is OFF.
data "external" "power_on" {
  program = ["${path.module}/power-on.sh"]
  query   = { id = digitalocean_droplet.this.id }
}

locals {
  connection = {
    # Changes when the VM is replaced, so the new one gets its system and its slots cleaned up. Apps
    # are not deployed again: each slot stays empty until its next deploy.
    id          = data.external.power_on.result.id
    host        = digitalocean_droplet.this.ipv4_address
    user        = "deploy"
    private_key = tls_private_key.deploy.private_key_openssh
  }
}

# Switches the VM to its server's system and gives it its host key.
module "nixos" {
  source = "../nixos"
  vm = {
    template   = var.template
    connection = sensitive(local.connection)
  }
}

# Same output for every VM module, so app deploys don't care where the VM runs. On NixOS it is ready
# only once the VM runs its system and has its host key.
output "connection" {
  sensitive = true
  value     = module.nixos.connection
}
