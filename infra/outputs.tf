output "artifact_registry_repository" {
  description = "Artifact Registry Docker repository path for container images."
  value       = "${var.gcp_region}-docker.pkg.dev/${var.gcp_project_id}/${google_artifact_registry_repository.site.repository_id}"
}

output "service_name" {
  description = "Cloud Run service name."
  value       = google_cloud_run_v2_service.site.name
}

output "service_url" {
  description = "Default Cloud Run *.run.app URL."
  value       = google_cloud_run_v2_service.site.uri
}

output "site_url" {
  description = "Public URL of the site (custom domain when configured, otherwise the Cloud Run URL)."
  value       = var.domain_name != "" ? "https://${var.domain_name}" : google_cloud_run_v2_service.site.uri
}

output "domain_mapping_records" {
  description = "DNS records to create at your DNS provider for the Cloud Run domain mapping."
  value       = try(google_cloud_run_domain_mapping.site[0].status[0].resource_records, [])
}
