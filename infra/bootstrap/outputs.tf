output "tf_state_bucket" {
  description = "GCS bucket storing Terraform state for infra/ root modules."
  value       = google_storage_bucket.tf_state.name
}

output "gcp_service_account" {
  description = "Service account email assumed by GitHub Actions."
  value       = google_service_account.github_deploy.email
}

output "gcp_workload_identity_provider" {
  description = "Workload Identity Provider resource name for google-github-actions/auth."
  value       = "projects/${data.google_project.current.number}/locations/global/workloadIdentityPools/${google_iam_workload_identity_pool.github.workload_identity_pool_id}/providers/${google_iam_workload_identity_pool_provider.github.workload_identity_pool_provider_id}"
}

output "github_variables" {
  description = "GitHub repository Actions variables managed by this module."
  value       = local.github_actions_variables
}
