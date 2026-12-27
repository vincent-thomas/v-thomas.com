variable "gcp_project_id" {
  description = "Google Cloud project ID to bootstrap for Cloud Run deployments."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", var.gcp_project_id))
    error_message = "The GCP project ID must be 6-30 characters of lowercase letters, digits, and hyphens, starting with a letter and ending with a letter or digit."
  }
}

variable "gcp_region" {
  description = "Google Cloud region for the Terraform state bucket and Cloud Run deployments."
  type        = string
  default     = "europe-west1"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z]+-[a-z]+[0-9]+$", var.gcp_region))
    error_message = "The GCP region must be a valid region identifier, such as europe-west1 or us-central1."
  }
}

variable "state_bucket_name" {
  description = "Globally unique GCS bucket name for Terraform state (defaults to <gcp_project_id>-tfstate)."
  type        = string
  default     = ""
  nullable    = false

  validation {
    condition = (
      var.state_bucket_name == "" ||
      can(regex("^[a-z0-9][a-z0-9._-]{1,61}[a-z0-9]$", var.state_bucket_name))
    )
    error_message = "The GCS bucket name must be empty or 3-63 characters of lowercase letters, digits, dots, underscores, and hyphens."
  }
}

variable "github_repository" {
  description = "GitHub repository allowed to authenticate via Workload Identity Federation (owner/repo)."
  type        = string
  default     = "vincent-thomas/v-thomas.com"
  nullable    = false

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "github_repository must be in owner/repo format."
  }
}

variable "service_name" {
  description = "Name of the Cloud Run service and Artifact Registry repository."
  type        = string
  default     = "v-thomas-com"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z](?:[a-z0-9-]{0,24}[a-z0-9])?$", var.service_name))
    error_message = "The service name must be 2-26 characters of lowercase letters, digits, and hyphens, starting with a letter and ending with a letter or digit."
  }
}

variable "domain_name" {
  description = "Optional custom domain mapped to the Cloud Run service (leave empty until domain ownership is verified in Google Search Console)."
  type        = string
  default     = ""
  nullable    = false

  validation {
    condition = (
      var.domain_name == "" ||
      can(regex("^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,63}$", var.domain_name))
    )
    error_message = "The domain name must be empty or a lowercase fully qualified domain name, such as v-thomas.com."
  }
}

variable "cloudflare_zone_name" {
  description = "Optional Cloudflare DNS zone name (e.g. v-thomas.com) for managing Cloud Run DNS and Google Search Console verification records."
  type        = string
  default     = ""
  nullable    = false

  validation {
    condition = (
      var.cloudflare_zone_name == "" ||
      can(regex("^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,63}$", var.cloudflare_zone_name))
    )
    error_message = "The Cloudflare zone name must be empty or a lowercase fully qualified domain name, such as v-thomas.com."
  }
}

variable "google_site_verification_token" {
  description = "Optional Google Search Console TXT verification token (e.g. google-site-verification=...) published to Cloudflare DNS."
  type        = string
  default     = ""
  nullable    = false

  validation {
    condition = (
      var.google_site_verification_token == "" ||
      can(regex("^google-site-verification=[A-Za-z0-9_-]+$", var.google_site_verification_token))
    )
    error_message = "google_site_verification_token must be empty or start with 'google-site-verification='."
  }
}
