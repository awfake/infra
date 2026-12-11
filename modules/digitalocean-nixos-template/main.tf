# Uploads a pre-built NixOS image to DigitalOcean as a custom image.

terraform {
  required_providers {
    digitalocean = {
      source  = "digitalocean/digitalocean"
      version = "2.111.0"
    }
  }
}

variable "image" {
  description = "Path to the image built by `nix build .#<template>`."
  type        = string
}

locals {
  # The template directory is the tofu root, so its name names the image.
  name = basename(abspath(path.root))
}

module "site" {
  source = "../digitalocean"
}

resource "digitalocean_spaces_bucket" "images" {
  name   = module.site.images_bucket
  region = module.site.region
}

resource "digitalocean_spaces_bucket_object" "image" {
  region = module.site.region
  bucket = digitalocean_spaces_bucket.images.name
  # The Nix store name starts with a hash of the build, so every new image gets a new key, and with
  # it a new custom image.
  key    = basename(var.image)
  source = var.image
  # The import needs a public URL. The image holds no secrets: only root's public key.
  acl = "public-read"
}

# Running VMs ignore image changes, so replacing the image doesn't touch them.
resource "digitalocean_custom_image" "this" {
  name    = local.name
  url     = "https://${digitalocean_spaces_bucket.images.name}.${module.site.region}.digitaloceanspaces.com/${digitalocean_spaces_bucket_object.image.key}"
  regions = [module.site.region]
}
