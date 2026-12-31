terraform {
  required_version = "~> 1.16.0"

  backend "gcs" {
    prefix = "bootstrap"
  }

  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.23.0"
    }
    github = {
      source  = "integrations/github"
      version = "~> 6.13.0"
    }
    google = {
      source  = "hashicorp/google"
      version = "~> 8.12.0"
    }
  }
}
