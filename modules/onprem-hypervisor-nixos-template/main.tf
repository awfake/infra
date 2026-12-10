# Uploads a pre-built NixOS image to the on-prem Proxmox hypervisor and then turns it into a template.

terraform {
  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "0.125.1"
    }
  }
}

variable "image" {
  description = "Path to the qcow2 image built by `nix build .#<template>`."
  type        = string
}

locals {
  # The template directory is the tofu root, so its name names the template.
  name = basename(abspath(path.root))
  tpl  = jsondecode(file("${path.root}/template.json"))
}

module "site" {
  source = "../onprem-hypervisor"
}

resource "proxmox_virtual_environment_file" "image" {
  node_name    = module.site.node
  datastore_id = module.site.import_datastore
  content_type = "import"

  source_file {
    path = var.image
    # The Nix store name starts with a hash of the build, so every new image gets a new file name.
    file_name = basename(var.image)
  }
}

resource "proxmox_virtual_environment_vm" "this" {
  vm_id     = local.tpl.id
  name      = "template-${local.name}"
  node_name = module.site.node
  tags      = ["tofu", "template"]
  template  = true
  bios      = local.tpl.bios
  machine   = local.tpl.machine

  operating_system {
    type = local.tpl.type
  }

  agent {
    enabled = true
  }

  # NixOS logs its console to ttyS0. Clones inherit this device.
  serial_device {}

  disk {
    interface    = local.tpl.disk
    datastore_id = module.site.datastore
    import_from  = proxmox_virtual_environment_file.image.id
  }

  network_device {
    bridge = module.site.bridge
  }

  initialization {
    datastore_id = module.site.datastore
    ip_config {
      ipv4 {
        address = "dhcp"
      }
    }
  }

  lifecycle {
    # The provider never re-imports the disk of an existing VM, so a new image needs a new template.
    # Servers are full clones and don't depend on the old one.
    replace_triggered_by = [proxmox_virtual_environment_file.image]

    precondition {
      condition     = strcontains(local.name, "nixos")
      error_message = "NixOS template directories must have \"nixos\" in their name."
    }
  }
}
