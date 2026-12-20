provider "openobserve" {
  endpoint = "http://openobserve.awfake.internal"
  username = "admin@openobserve.local"
  password = random_password.openobserve_admin.result
  org_id   = "default"
}

# The dashboards of Grafana (dashboards/), again for OpenObserve. openobserve/dashboards/<name>.json
# places the panels of openobserve/widgets/ in tabs, on a grid of 48 columns. OpenObserve has no
# library panels, so the widgets are only files.
locals {
  openobserve_dashboards = {
    for f in fileset("${path.module}/openobserve/dashboards", "*.json") :
    trimsuffix(f, ".json") => jsondecode(file("${path.module}/openobserve/dashboards/${f}"))
  }
}

resource "openobserve_dashboard" "dashboard" {
  for_each = local.openobserve_dashboards
  dashboard_json = jsonencode({
    version     = 8
    title       = each.value.title
    description = ""
    variables   = { list = each.value.variables, showDynamicFilters = false }
    defaultDatetimeDuration = {
      type               = "relative"
      relativeTimePeriod = "1h"
    }
    tabs = [
      for i, t in each.value.tabs : {
        # The first tab's id is the one OpenObserve gives a new dashboard.
        tabId = i == 0 ? "default" : lower(t.name)
        name  = t.name
        panels = [
          for j, p in t.panels : merge(jsondecode(file("${path.module}/openobserve/widgets/${p.widget}.json")), {
            id     = replace(p.widget, "/", "_")
            layout = { x = p.x, y = p.y, w = p.w, h = p.h, i = j + 1 }
          })
        ]
      }
    ]
  })
  depends_on = [terraform_data.openobserve_admin, module.dns]
}
