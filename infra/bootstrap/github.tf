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
    var.google_site_verification_token != "" ? { GOOGLE_SITE_VERIFICATION_TOKEN = var.google_site_verification_token } : {},
  )
}

resource "github_actions_variable" "ci" {
  for_each = local.github_actions_variables

  repository    = local.github_repo
  variable_name = each.key
  value         = each.value
}
