terraform {
  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "0.125.1"
    }
    tls = {
      source = "hashicorp/tls"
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

variable "name" {
  description = "VM name and hostname. Must be unique on the hypervisor."
  type        = string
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
  # Hardware settings must match the template: the provider does not inherit them on later
  # plans and would "fix" the VM back to its own defaults.
  tpl    = jsondecode(file("${path.module}/../../templates/${var.template}/template.json"))
  nixos  = fileexists("${path.module}/../../templates/${var.template}/configuration.nix")
  subnet = cidrsubnet("${module.site.gateway}/${module.site.prefix}", 0, 0)
}

module "site" {
  source = "../onprem-hypervisor"
}

# Only this server's state holds the private key, so the VM trusts nothing but its own deploys.
resource "tls_private_key" "deploy" {
  algorithm = "ED25519"
}

resource "proxmox_virtual_environment_vm" "this" {
  name      = var.name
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
    # Docker's bridges also report addresses, so only wait for one on the LAN.
    wait_for_ip {
      ipv4  = true
      cidrs = [local.subnet]
    }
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
      # The router keeps a lease per MAC, and the MAC stays the same for the life of the VM.
      ipv4 {
        address = "dhcp"
      }
    }
    dns {
      servers = module.site.dns
    }
    dynamic "user_account" {
      for_each = local.nixos ? [1] : []
      content {
        username = "deploy"
        keys     = [trimspace(tls_private_key.deploy.public_key_openssh)]
      }
    }
  }
}

locals {
  # The agent lists addresses per interface; the LAN one is on the NIC that Proxmox gave our MAC.
  ip = one([
    for i, mac in proxmox_virtual_environment_vm.this.mac_addresses : proxmox_virtual_environment_vm.this.ipv4_addresses[i][0]
    if lower(mac) == lower(proxmox_virtual_environment_vm.this.network_device[0].mac_address)
  ])
}

locals {
  connection = {
    # Changes when the VM is replaced, so the new one gets its system and its slots cleaned up. Apps
    # are not deployed again: each slot stays empty until its next deploy.
    id          = proxmox_virtual_environment_vm.this.id
    host        = local.ip
    user        = "deploy"
    private_key = tls_private_key.deploy.private_key_openssh
  }
}

# Switches the VM to its server's system and gives it its host key.
module "nixos" {
  source = "../nixos"
  count  = local.nixos ? 1 : 0
  vm = {
    template   = var.template
    connection = sensitive(local.connection)
  }
}

# Same output for every VM module, so app deploys don't care where the VM runs. On NixOS it is ready
# only once the VM runs its system and has its host key.
output "connection" {
  sensitive = true
  value     = local.nixos ? module.nixos[0].connection : merge(local.connection, { host_key = null })
}
