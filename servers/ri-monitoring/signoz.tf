terraform {
  required_providers {
    signoz = {
      source  = "SigNoz/signoz"
      version = "0.1.7"
    }
  }
}

provider "signoz" {
  endpoint = "http://signoz.awfake.internal"
  # SigNoz takes every request as its root user's (signoz.nix), but the provider wants a token.
  access_token = "unused"
}

# The dashboards of Grafana (dashboards/), again for SigNoz. signoz/dashboards/<name>.json places the
# panels of signoz/widgets/ in sections, on a grid of 12 columns. SigNoz has no library panels, so the
# widgets are only files.
locals {
  signoz_dashboards = {
    for f in fileset("${path.module}/signoz/dashboards", "*.json") :
    trimsuffix(f, ".json") => jsondecode(file("${path.module}/signoz/dashboards/${f}"))
  }
}

resource "signoz_dashboard" "dashboard" {
  for_each       = local.signoz_dashboards
  schema_version = "v6"
  name           = each.key
  tags           = []
  spec = {
    display   = { name = each.value.title }
    variables = each.value.variables
    # A panel's id is its widget's path, but SigNoz takes no slash or dot in it.
    panels = merge([
      for s in each.value.layouts : {
        for p in s.panels : replace(p.widget, "/", "_") => jsondecode(file("${path.module}/signoz/widgets/${p.widget}.json"))
      }
    ]...)
    layouts = [
      for s in each.value.layouts : {
        grid = {
          kind = "Grid"
          spec = {
            display = can(s.title) ? { title = s.title, collapse = { open = true } } : null
            items = [
              for p in s.panels : {
                x       = p.x
                y       = p.y
                width   = p.width
                height  = p.height
                content = { ref = "#/spec/panels/${replace(p.widget, "/", "_")}" }
              }
            ]
          }
        }
      }
    ]
  }
  depends_on = [module.dns]
}
