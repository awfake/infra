# Lets NetBird peers resolve a server's domains to its address. Each domain is a NetBird zone of its
# own, which holds only that name: a zone for a whole parent domain would hide its other names.

terraform {
  required_providers {
    netbird = {
      source  = "netbirdio/netbird"
      version = "0.0.11"
    }
  }
}

variable "domains" {
  type = set(string)
}

variable "vm" {
  description = "The VM module's outputs."
  type = object({
    connection = object({
      host = string
    })
  })
}

data "netbird_group" "all" {
  name = "All"
}

resource "netbird_dns_zone" "this" {
  for_each            = var.domains
  name                = each.key
  domain              = each.key
  distribution_groups = [data.netbird_group.all.id]
}

resource "netbird_dns_record" "this" {
  for_each = var.domains
  zone_id  = netbird_dns_zone.this[each.key].id
  name     = each.key
  type     = "A"
  content  = nonsensitive(var.vm.connection.host)
  ttl      = 300
}
