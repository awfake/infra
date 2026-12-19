module "vm" {
  source   = "../../modules/onprem-vm"
  name     = "ri-monitoring"
  template = "nixos-onprem"
  cores    = 1
  memory   = 2048
  disk     = 20
}

module "dns" {
  source  = "../../modules/netbird-dns"
  host    = module.vm.connection.netbird_ip
  domains = ["grafana.awfake.internal", "metrics.awfake.internal"]
}

terraform {
  required_providers {
    grafana = {
      source  = "grafana/grafana"
      version = "5.3.0"
    }
    random = {
      source = "hashicorp/random"
    }
  }
}

# Grafana's admin, for the widgets below. configuration.nix reads the password from the VM.
resource "random_password" "grafana_admin" {
  length  = 32
  special = false
}

resource "terraform_data" "grafana_admin" {
  triggers_replace = [sha256(random_password.grafana_admin.result), module.vm.connection.id]

  provisioner "local-exec" {
    environment = {
      HOST     = nonsensitive(module.vm.connection.host)
      HOST_KEY = nonsensitive(module.vm.connection.host_key)
      PASSWORD = random_password.grafana_admin.result
    }
    command = <<-EOT
      known_hosts=$(mktemp) && trap 'rm -f "$known_hosts"' EXIT
      echo "$HOST $HOST_KEY" >"$known_hosts"
      printf '%s' "$PASSWORD" | ssh -o StrictHostKeyChecking=yes -o UserKnownHostsFile="$known_hosts" -o LogLevel=ERROR "root@$HOST" '
        set -e
        umask 077 && mkdir -p /var/lib/grafana-admin
        cat >/var/lib/grafana-admin/password
        systemctl restart grafana.service'
    EOT
  }
}

provider "grafana" {
  url  = "http://grafana.awfake.internal"
  auth = "admin:${random_password.grafana_admin.result}"
}

# Panels that anyone can add to a dashboard of their own, from widgets/. They use the dashboard's
# `vm` variable.
resource "grafana_folder" "widgets" {
  title      = "Widgets"
  depends_on = [terraform_data.grafana_admin, module.dns]
}

resource "grafana_library_panel" "widget" {
  for_each   = fileset("${path.module}/widgets", "*.json")
  uid        = trimsuffix(each.value, ".json")
  name       = jsondecode(file("${path.module}/widgets/${each.value}")).title
  folder_uid = grafana_folder.widgets.uid
  model_json = file("${path.module}/widgets/${each.value}")
}
