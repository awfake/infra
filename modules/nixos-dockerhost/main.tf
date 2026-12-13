# What a NixOS Docker host (templates/nixos/dockerhost-rootless.nix) needs for its slots: app
# repositories can deploy to them, and NetBird peers can resolve their domains.

variable "host" {
  description = "The NixOS module's `connection` output."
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
  description = "The server's slots.json, see modules/nixos-dockerhost-slot."
  type        = any
}

module "slot" {
  source = "../nixos-dockerhost-slot"
  host   = var.host
  slots  = var.slots
}

module "dns" {
  source  = "../netbird-dns"
  vm      = { connection = var.host }
  domains = [for slot in var.slots : slot.domain]
}
