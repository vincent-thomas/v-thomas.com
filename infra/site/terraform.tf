terraform {
  required_version = "~> 1.16.0"

  backend "gcs" {
    prefix = "production"
  }

  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.23.0"
    }
    google = {
      source  = "hashicorp/google"
      version = "~> 8.12.0"
    }
    time = {
      source  = "hashicorp/time"
      version = "~> 0.13.0"
    }
  }
}
