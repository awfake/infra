terraform {
  required_providers {
    proxmox = {
      source = "bpg/proxmox"
      version = "0.125.1"
    }
  }
}

variable "template" {
  type = string

  validation {
    condition     = fileexists("${path.module}/../../templates/${var.template}/template.json")
    error_message = "template must be the name of a directory in templates/ that has a template.json."
  }
}

# Written as a plain string literal in each server's main.tf: scripts/tofu-all.sh and CI read it
# from there, to check IPs are unique and to reach the VM.
variable "ip" {
  type = string
}

variable "cores" {
  type = number
}

variable "memory" {
  description = "MiB"
  type        = number
}

variable "disk" {
  description = "GiB"
  type        = number
}

locals {
  # The server directory is the tofu root, so its name names the VM and the NixOS host.
  name = basename(abspath(path.root))
  # Hardware settings must match the template: the provider does not inherit them on later
  # plans and would "fix" the VM back to its own defaults.
  tpl = jsondecode(file("${path.module}/../../templates/${var.template}/template.json"))
}

module "site" {
  source = "../onprem-hypervisor"
}

resource "proxmox_virtual_environment_vm" "this" {
  name      = local.name
  node_name = module.site.node
  tags      = ["tofu", var.template]
  on_boot   = true
  bios      = local.tpl.bios
  machine   = local.tpl.machine

  clone {
    vm_id = local.tpl.id
  }

  operating_system {
    type = local.tpl.type
  }

  # UEFI keeps its boot entries here. Settings match what Proxmox creates for Windows by default.
  dynamic "efi_disk" {
    for_each = local.tpl.bios == "ovmf" ? [1] : []
    content {
      datastore_id      = module.site.datastore
      type              = "4m"
      pre_enrolled_keys = true
    }
  }

  agent {
    enabled = true
  }

  cpu {
    cores = var.cores
    type  = "x86-64-v2-AES"
  }

  # The balloon device lets the guest report its real memory use to Proxmox. floating is the
  # lower limit; at full size, Proxmox never takes memory back from the guest.
  memory {
    dedicated = var.memory
    floating  = var.memory
  }

  # NixOS grows its root partition to this size on boot. On Windows, Cloudbase-Init's
  # ExtendVolumesPlugin does the same, if it is turned on in the template.
  disk {
    interface    = local.tpl.disk
    datastore_id = module.site.datastore
    size         = var.disk
  }

  network_device {
    bridge = module.site.bridge
  }

  initialization {
    datastore_id = module.site.datastore
    ip_config {
      ipv4 {
        address = "${var.ip}/${module.site.prefix}"
        gateway = module.site.gateway
      }
    }
    dns {
      servers = module.site.dns
    }
  }

  lifecycle {
    # CI deploys NixOS to every server that has a configuration.nix.
    precondition {
      condition     = fileexists("${path.root}/configuration.nix") == strcontains(var.template, "nixos")
      error_message = "Servers on a NixOS template (name contains \"nixos\") need a configuration.nix. Other servers must not have one."
    }
    # Text check only, but it catches a template changed in main.tf and not in configuration.nix.
    precondition {
      condition     = !strcontains(var.template, "nixos") || strcontains(try(file("${path.root}/configuration.nix"), ""), "templates/${var.template}/base.nix")
      error_message = "configuration.nix must import ../../templates/${var.template}/base.nix."
    }
  }
}
