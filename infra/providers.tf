provider "google" {
  project = var.gcp_project_id
  region  = var.gcp_region
  scopes = [
    "https://www.googleapis.com/auth/cloud-platform",
    "https://www.googleapis.com/auth/siteverification",
  ]
}

provider "cloudflare" {}
