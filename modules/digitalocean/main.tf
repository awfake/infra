# Settings of our DigitalOcean account.

output "region" {
  value = "fra1"
}

# Holds the template images: DigitalOcean imports custom images only from a URL.
# Bucket names are global across all of DigitalOcean.
output "images_bucket" {
  value = "ri-nixos-images"
}
