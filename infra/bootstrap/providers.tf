provider "google" {
  project = var.gcp_project_id
  region  = var.gcp_region
}

provider "github" {
  owner = local.github_owner
}

provider "cloudflare" {}

provider "netbird" {
  token = var.enable_netbird ? null : "unused"
}
