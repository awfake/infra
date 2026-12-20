module "vm" {
  source   = "../../modules/onprem-vm"
  name     = "ri-monitoring"
  template = "nixos-onprem"
  # Most of it for Sentry (sentry.nix), which wants 7 GB even with only errors.
  cores  = 4
  memory = 12288
  # Sentry's ClickHouse needs AVX2.
  cpu_type = "x86-64-v3"
  disk     = 60
}

module "dns" {
  source  = "../../modules/netbird-dns"
  host    = module.vm.connection.netbird_ip
  domains = ["grafana.awfake.internal", "metrics.awfake.internal", "sentry.awfake.internal"]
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
	# Only for signoz-removed.tf.
    signoz = {
      source  = "SigNoz/signoz"
      version = "0.1.7"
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

# Sentry's admin (sentry.nix), the only one that can log in until it invites others. The state is
# encrypted, so the VM keeps the password too: `ssh root@<VM> cat /var/lib/sentry-admin/password`.
resource "random_password" "sentry_admin" {
  length  = 32
  special = false
}

resource "terraform_data" "sentry_admin" {
  triggers_replace = [sha256(random_password.sentry_admin.result), module.vm.connection.id]

  provisioner "local-exec" {
    environment = {
      HOST     = nonsensitive(module.vm.connection.host)
      HOST_KEY = nonsensitive(module.vm.connection.host_key)
      PASSWORD = random_password.sentry_admin.result
    }
    # The first start of Sentry installs it, which takes many minutes.
    command = <<-EOT
      known_hosts=$(mktemp) && trap 'rm -f "$known_hosts"' EXIT
      echo "$HOST $HOST_KEY" >"$known_hosts"
      printf '%s' "$PASSWORD" | ssh -o StrictHostKeyChecking=yes -o UserKnownHostsFile="$known_hosts" -o LogLevel=ERROR "root@$HOST" '
        set -e
        read -r password || true
        umask 077 && mkdir -p /var/lib/sentry-admin
        printf "%s" "$password" >/var/lib/sentry-admin/password
        systemctl start sentry.service
        cd /var/lib/sentry
        docker compose --env-file .env.custom run --rm -T web createuser --superuser --no-input --force-update \
          --email admin@sentry.awfake.internal --password "$password"'
    EOT
  }
}

provider "grafana" {
  url  = "http://grafana.awfake.internal"
  auth = "admin:${random_password.grafana_admin.result}"
}

# The widgets of dashboards/, from widgets/<dashboard>/, as panels that anyone can add to a dashboard
# of their own. Such a dashboard needs the variables they use, like those of dashboards/.
locals {
  widgets = {
    for f in fileset("${path.module}/widgets", "*/*.json") :
    f => {
      folder = dirname(f)
      json   = file("${path.module}/widgets/${f}")
    }
  }
}

resource "grafana_folder" "widgets" {
  title      = "Widgets"
  depends_on = [terraform_data.grafana_admin, module.dns]
}

# widgets/<name>/ holds the widgets of dashboards/<name>.json, and its folder takes that dashboard's title.
resource "grafana_folder" "widget_folder" {
  for_each          = toset([for w in local.widgets : w.folder])
  title             = jsondecode(file("${path.module}/dashboards/${each.key}.json")).title
  parent_folder_uid = grafana_folder.widgets.uid
}

resource "grafana_library_panel" "widget" {
  for_each   = local.widgets
  name       = jsondecode(each.value.json).title
  folder_uid = grafana_folder.widget_folder[each.value.folder].uid
  model_json = each.value.json
}

# NetBird's management server, read by the "netbird" job of configuration.nix. NB_MANAGEMENT_URL is
# from CI; unset means NetBird's cloud, which has no metrics for us.
data "external" "netbird_url" {
  program = ["sh", "-c", "jq -n '{url: (env.NB_MANAGEMENT_URL // \"\")}'"]
}

locals {
  netbird_targets = [
    for p in regexall("^(https?)://([^/]+)(.*?)/?$", data.external.netbird_url.result.url) : {
      targets = [p[1]]
      labels  = { __scheme__ = p[0], __metrics_path__ = "${p[2]}/metrics" }
    }
  ]
}

resource "terraform_data" "netbird_targets" {
  triggers_replace = [jsonencode(local.netbird_targets), module.vm.connection.id]

  provisioner "local-exec" {
    environment = {
      HOST     = nonsensitive(module.vm.connection.host)
      HOST_KEY = nonsensitive(module.vm.connection.host_key)
      TARGETS  = jsonencode(local.netbird_targets)
    }
    # VictoriaMetrics reads the file again each minute.
    command = <<-EOT
      known_hosts=$(mktemp) && trap 'rm -f "$known_hosts"' EXIT
      echo "$HOST $HOST_KEY" >"$known_hosts"
      printf '%s' "$TARGETS" | ssh -o StrictHostKeyChecking=yes -o UserKnownHostsFile="$known_hosts" -o LogLevel=ERROR "root@$HOST" '
        set -e
        mkdir -p /var/lib/netbird-metrics
        cat >/var/lib/netbird-metrics/targets.json'
    EOT
  }
}
