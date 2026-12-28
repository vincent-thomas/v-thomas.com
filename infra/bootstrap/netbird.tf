resource "netbird_user" "github_deploy" {
  name            = "${var.service_name} GitHub Actions"
  is_service_user = true
  role            = "admin"
}

resource "netbird_token" "github_deploy" {
  user_id         = netbird_user.github_deploy.id
  name            = "${var.service_name} GitHub Actions"
  expiration_days = 365
}
