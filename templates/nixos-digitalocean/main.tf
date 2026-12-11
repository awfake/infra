# Applied by the nixos-template workflow, which builds the image and passes its path in.
variable "image" {
  type = string
}

module "template" {
  source = "../../modules/digitalocean-nixos-template"
  image  = var.image
}
