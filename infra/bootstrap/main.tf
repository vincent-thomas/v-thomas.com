locals {
  state_bucket_name = var.state_bucket_name != "" ? var.state_bucket_name : "${var.gcp_project_id}-tfstate"

  github_deploy_project_roles = toset([
    "roles/artifactregistry.admin",
    "roles/compute.instanceAdmin.v1",
    "roles/compute.networkAdmin",
    "roles/compute.osAdminLogin",
    "roles/compute.securityAdmin",
    "roles/iam.serviceAccountAdmin",
    "roles/iam.serviceAccountUser",
    "roles/iap.tunnelResourceAccessor",
    "roles/run.admin",
    "roles/secretmanager.admin",
    "roles/serviceusage.serviceUsageAdmin",
  ])

  github_preview_project_roles = toset([
    "roles/artifactregistry.writer",
    "roles/iam.serviceAccountUser",
    "roles/run.developer",
  ])
}

data "google_project" "current" {
  project_id = var.gcp_project_id
}

resource "google_project_service" "bootstrap_apis" {
  for_each = toset([
    "cloudresourcemanager.googleapis.com",
    "iam.googleapis.com",
    "iamcredentials.googleapis.com",
    "secretmanager.googleapis.com",
    "serviceusage.googleapis.com",
    "storage.googleapis.com",
  ])

  project            = var.gcp_project_id
  service            = each.value
  disable_on_destroy = false
}

resource "google_storage_bucket" "tf_state" {
  name                        = local.state_bucket_name
  location                    = var.gcp_region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = false

  versioning {
    enabled = true
  }

  depends_on = [google_project_service.bootstrap_apis["storage.googleapis.com"]]
}

resource "google_service_account" "github_deploy" {
  account_id   = "github-deploy"
  display_name = "GitHub Actions infrastructure deployer"

  depends_on = [google_project_service.bootstrap_apis["iam.googleapis.com"]]
}

resource "google_service_account" "github_preview" {
  account_id   = "github-preview"
  display_name = "GitHub Actions Cloud Run PR preview deployer"

  depends_on = [google_project_service.bootstrap_apis["iam.googleapis.com"]]
}

resource "google_project_iam_member" "github_deploy_roles" {
  for_each = local.github_deploy_project_roles

  project = var.gcp_project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.github_deploy.email}"

  depends_on = [google_project_service.bootstrap_apis["cloudresourcemanager.googleapis.com"]]
}

resource "google_project_iam_member" "github_preview_roles" {
  for_each = local.github_preview_project_roles

  project = var.gcp_project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.github_preview.email}"

  depends_on = [google_project_service.bootstrap_apis["cloudresourcemanager.googleapis.com"]]
}

resource "google_storage_bucket_iam_member" "github_deploy_state" {
  for_each = toset([
    "roles/storage.legacyBucketReader",
    "roles/storage.objectAdmin",
  ])

  bucket = google_storage_bucket.tf_state.name
  role   = each.value
  member = "serviceAccount:${google_service_account.github_deploy.email}"
}

resource "google_iam_workload_identity_pool" "github" {
  workload_identity_pool_id = "github"
  display_name              = "GitHub Actions"

  depends_on = [
    google_project_service.bootstrap_apis["iam.googleapis.com"],
    google_project_service.bootstrap_apis["iamcredentials.googleapis.com"],
  ]
}

resource "google_iam_workload_identity_pool_provider" "github" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "github"
  display_name                       = "GitHub Actions OIDC"

  attribute_mapping = {
    "google.subject"       = "assertion.sub"
    "attribute.actor"      = "assertion.actor"
    "attribute.repository" = "assertion.repository"
    "attribute.ref"        = "assertion.ref"
  }

  attribute_condition = "assertion.repository == '${var.github_repository}'"

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
}

resource "google_service_account_iam_member" "github_wif" {
  service_account_id = google_service_account.github_deploy.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/projects/${data.google_project.current.number}/locations/global/workloadIdentityPools/${google_iam_workload_identity_pool.github.workload_identity_pool_id}/attribute.ref/refs/heads/main"
}

resource "google_service_account_iam_member" "github_preview_wif" {
  service_account_id = google_service_account.github_preview.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/projects/${data.google_project.current.number}/locations/global/workloadIdentityPools/${google_iam_workload_identity_pool.github.workload_identity_pool_id}/attribute.repository/${var.github_repository}"
}

resource "google_secret_manager_secret" "nixos_vm_sops_age_key" {
  secret_id = "nixos-vm-sops-age-key"

  replication {
    auto {}
  }

  lifecycle {
    prevent_destroy = true
  }

  depends_on = [google_project_service.bootstrap_apis["secretmanager.googleapis.com"]]
}

resource "google_secret_manager_secret" "netbird_vm_sops_age_key" {
  secret_id = "netbird-vm-sops-age-key"

  replication {
    auto {}
  }

  lifecycle {
    prevent_destroy = true
  }

  depends_on = [google_project_service.bootstrap_apis["secretmanager.googleapis.com"]]
}
