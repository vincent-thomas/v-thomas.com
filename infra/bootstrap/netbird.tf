resource "netbird_user" "github_deploy" {
  count = var.enable_netbird ? 1 : 0

  name            = "${var.service_name} GitHub Actions"
  is_service_user = true
  role            = "admin"
}

resource "netbird_token" "github_deploy" {
  count = var.enable_netbird ? 1 : 0

  user_id         = netbird_user.github_deploy[0].id
  name            = "${var.service_name} GitHub Actions"
  expiration_days = 365
}
