# Only to drop SigNoz's dashboards from the state: Tofu needs their provider for that, and reads each
# dashboard from SigNoz first. Delete this file after one apply.
removed {
  from = signoz_dashboard.dashboard
}

provider "signoz" {
  endpoint     = "http://signoz.awfake.internal"
  access_token = "unused"
}
