locals {
  manage_cloudflare_dns = var.cloudflare_zone_name != "" && var.domain_name != ""
  is_apex_domain        = local.manage_cloudflare_dns && var.domain_name == var.cloudflare_zone_name

  # Google Cloud Run custom domain mapping static targets.
  # Verified against google_cloud_run_domain_mapping.site[0].status[0].resource_records in the check block below.
  cloud_run_apex_a = [
    "216.239.32.21",
    "216.239.34.21",
    "216.239.36.21",
    "216.239.38.21",
  ]

  cloud_run_apex_aaaa = [
    "2001:4860:4802:32::15",
    "2001:4860:4802:34::15",
    "2001:4860:4802:36::15",
    "2001:4860:4802:38::15",
  ]

  cloud_run_dns_records = !local.manage_cloudflare_dns ? {} : (
    local.is_apex_domain ? merge(
      { for idx, ip in local.cloud_run_apex_a : "A-${idx}" => { type = "A", content = ip } },
      { for idx, ip in local.cloud_run_apex_aaaa : "AAAA-${idx}" => { type = "AAAA", content = ip } },
      ) : {
      "CNAME-0" = {
        type    = "CNAME"
        content = "ghs.googlehosted.com"
      }
    }
  )
}

data "cloudflare_zones" "site" {
  count  = local.manage_cloudflare_dns ? 1 : 0
  name   = var.cloudflare_zone_name
  status = "active"
}

data "google_site_verification_token" "site" {
  count = local.manage_cloudflare_dns ? 1 : 0

  type                = "INET_DOMAIN"
  identifier          = var.cloudflare_zone_name
  verification_method = "DNS_TXT"

  depends_on = [google_project_service.apis["siteverification.googleapis.com"]]
}

resource "cloudflare_dns_record" "google_site_verification" {
  count = local.manage_cloudflare_dns ? 1 : 0

  zone_id = data.cloudflare_zones.site[0].result[0].id
  name    = var.cloudflare_zone_name
  type    = "TXT"
  content = "\"${data.google_site_verification_token.site[0].token}\""
  ttl     = 1
  comment = "Google Site Verification for Cloud Run (${var.service_name})"

  lifecycle {
    precondition {
      condition     = length(data.cloudflare_zones.site[0].result) == 1
      error_message = "Expected exactly one active Cloudflare zone named ${var.cloudflare_zone_name}."
    }
  }
}

resource "time_sleep" "wait_for_verification_dns" {
  count = local.manage_cloudflare_dns ? 1 : 0

  create_duration = "20s"

  triggers = {
    record_id = cloudflare_dns_record.google_site_verification[0].id
    content   = cloudflare_dns_record.google_site_verification[0].content
  }
}

resource "google_site_verification_web_resource" "site" {
  count = local.manage_cloudflare_dns ? 1 : 0

  site {
    type       = "INET_DOMAIN"
    identifier = var.cloudflare_zone_name
  }

  verification_method = "DNS_TXT"

  depends_on = [time_sleep.wait_for_verification_dns]
}

resource "cloudflare_dns_record" "cloud_run" {
  for_each = local.cloud_run_dns_records

  zone_id = data.cloudflare_zones.site[0].result[0].id
  name    = var.domain_name
  type    = each.value.type
  content = each.value.content
  ttl     = 1
  proxied = false
  comment = "Cloud Run domain mapping for ${var.service_name}"

  depends_on = [google_cloud_run_domain_mapping.site]

  lifecycle {
    precondition {
      condition     = length(data.cloudflare_zones.site[0].result) == 1
      error_message = "Expected exactly one active Cloudflare zone named ${var.cloudflare_zone_name}."
    }
    precondition {
      condition     = var.domain_name == var.cloudflare_zone_name || endswith(var.domain_name, ".${var.cloudflare_zone_name}")
      error_message = "domain_name (${var.domain_name}) must equal cloudflare_zone_name (${var.cloudflare_zone_name}) or be a subdomain of it."
    }
  }
}

check "cloud_run_dns_matches_mapping" {
  assert {
    condition = !local.manage_cloudflare_dns || toset([
      for r in try(google_cloud_run_domain_mapping.site[0].status[0].resource_records, []) :
      "${r.type}:${trimsuffix(r.rrdata, ".")}"
      ]) == toset([
      for r in values(local.cloud_run_dns_records) :
      "${r.type}:${trimsuffix(r.content, ".")}"
    ])
    error_message = "Cloud Run domain mapping returned DNS records that differ from infra/site/dns.tf; update cloud_run_dns_records to match."
  }
}
