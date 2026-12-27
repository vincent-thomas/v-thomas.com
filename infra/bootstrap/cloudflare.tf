data "cloudflare_zones" "site" {
  count  = var.cloudflare_zone_name != "" ? 1 : 0
  name   = var.cloudflare_zone_name
  status = "active"
}

data "cloudflare_api_token_permission_groups_list" "zone" {
  count = var.cloudflare_zone_name != "" ? 1 : 0
  scope = "com.cloudflare.api.account.zone"
}

locals {
  cloudflare_zone_read_id = var.cloudflare_zone_name == "" ? "" : one([
    for group in data.cloudflare_api_token_permission_groups_list.zone[0].result :
    group.id if group.name == "Zone Read"
  ])

  cloudflare_dns_write_id = var.cloudflare_zone_name == "" ? "" : one([
    for group in data.cloudflare_api_token_permission_groups_list.zone[0].result :
    group.id if group.name == "DNS Write"
  ])
}

resource "cloudflare_api_token" "github_dns" {
  count = var.cloudflare_zone_name != "" ? 1 : 0

  name = "${var.service_name} GitHub Actions DNS"

  policies = [
    {
      effect = "allow"
      permission_groups = [
        { id = local.cloudflare_zone_read_id },
        { id = local.cloudflare_dns_write_id },
      ]
      resources = jsonencode({
        "com.cloudflare.api.account.zone.${data.cloudflare_zones.site[0].result[0].id}" = "*"
      })
    },
  ]

  lifecycle {
    precondition {
      condition     = length(data.cloudflare_zones.site[0].result) == 1
      error_message = "Expected exactly one active Cloudflare zone named ${var.cloudflare_zone_name}."
    }
  }
}
