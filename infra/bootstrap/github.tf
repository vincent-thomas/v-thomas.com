locals {
  github_repo_parts = split("/", var.github_repository)
  github_owner      = local.github_repo_parts[0]
  github_repo       = local.github_repo_parts[1]

  github_actions_variables = merge(
    {
      GCP_PROJECT_ID                 = var.gcp_project_id
      GCP_REGION                     = var.gcp_region
      GCP_WORKLOAD_IDENTITY_PROVIDER = "projects/${data.google_project.current.number}/locations/global/workloadIdentityPools/${google_iam_workload_identity_pool.github.workload_identity_pool_id}/providers/${google_iam_workload_identity_pool_provider.github.workload_identity_pool_provider_id}"
      GCP_SERVICE_ACCOUNT            = google_service_account.github_deploy.email
      TF_STATE_BUCKET                = google_storage_bucket.tf_state.name
      CLOUD_RUN_SERVICE              = var.service_name
    },
    var.domain_name != "" ? { CLOUD_RUN_DOMAIN = var.domain_name } : {},
    var.cloudflare_zone_name != "" ? { CLOUDFLARE_ZONE_NAME = var.cloudflare_zone_name } : {},
  )
}

resource "github_actions_variable" "ci" {
  for_each = local.github_actions_variables

  repository    = local.github_repo
  variable_name = each.key
  value         = each.value
}

resource "github_actions_secret" "cloudflare_api_token" {
  count = var.cloudflare_zone_name != "" ? 1 : 0

  repository  = local.github_repo
  secret_name = "CLOUDFLARE_API_TOKEN"
  value       = cloudflare_api_token.github_dns[0].value
}

resource "github_actions_secret" "netbird_pat" {
  count = var.enable_netbird ? 1 : 0

  repository  = local.github_repo
  secret_name = "NB_PAT"
  value       = netbird_token.github_deploy[0].token
}
