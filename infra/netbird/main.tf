terraform {
  required_version = "~> 1.16.0"

  backend "gcs" {
    prefix = "netbird"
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
  }
}

provider "google" {
  project = var.gcp_project_id
  region  = var.gcp_region
  zone    = var.gcp_zone
}

provider "cloudflare" {}

locals {
  infra_config   = jsondecode(file("${path.module}/../config.json"))
  netbird_domain = local.infra_config.netbird_domain
}

variable "gcp_project_id" {
  description = "Google Cloud project ID that owns the NetBird VM."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", var.gcp_project_id))
    error_message = "The GCP project ID must be 6-30 characters of lowercase letters, digits, and hyphens, starting with a letter and ending with a letter or digit."
  }
}

variable "gcp_region" {
  description = "Google Cloud region for the NetBird VPC and static IP."
  type        = string
  default     = "europe-west1"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z]+-[a-z]+[0-9]+$", var.gcp_region))
    error_message = "The GCP region must be a valid region identifier, such as europe-west1 or us-central1."
  }
}

variable "gcp_zone" {
  description = "Google Cloud zone for the NetBird VM."
  type        = string
  default     = "europe-west1-b"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z]+-[a-z]+[0-9]+-[a-z]$", var.gcp_zone))
    error_message = "The GCP zone must be a valid zone identifier, such as europe-west1-b."
  }
}

variable "vm_name" {
  description = "Name of the NetBird GCE instance and service account."
  type        = string
  default     = "netbird-vm"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z](?:[a-z0-9-]{0,28}[a-z0-9])?$", var.vm_name))
    error_message = "The VM name must be 1-30 characters of lowercase letters, digits, and hyphens, starting with a letter and ending with a letter or digit."
  }
}

variable "machine_type" {
  description = "GCE machine type for the NetBird VM."
  type        = string
  default     = "e2-micro"
  nullable    = false
}

variable "boot_disk_size_gb" {
  description = "Boot disk size in GB for the NetBird VM."
  type        = number
  default     = 20
  nullable    = false

  validation {
    condition     = var.boot_disk_size_gb >= 10 && floor(var.boot_disk_size_gb) == var.boot_disk_size_gb
    error_message = "boot_disk_size_gb must be an integer greater than or equal to 10."
  }
}

variable "cloudflare_zone_name" {
  description = "Cloudflare DNS zone name for the NetBird DNS record."
  type        = string
  default     = "v-thomas.com"
  nullable    = false

  validation {
    condition     = can(regex("^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,63}$", var.cloudflare_zone_name))
    error_message = "The Cloudflare zone name must be a lowercase fully qualified domain name, such as v-thomas.com."
  }
}

module "vm" {
  source = "../modules/nixos-gce-vm"

  gcp_project_id               = var.gcp_project_id
  gcp_region                   = var.gcp_region
  gcp_zone                     = var.gcp_zone
  vm_name                      = var.vm_name
  machine_type                 = var.machine_type
  boot_disk_size_gb            = var.boot_disk_size_gb
  subnet_cidr                  = "10.21.0.0/24"
  network_description          = "Dedicated VPC for self-hosted NetBird control plane (${var.vm_name})"
  service_account_display_name = "${var.vm_name} self-hosted NetBird runtime"
  sops_age_key_secret_id       = "netbird-vm-sops-age-key"
  extra_tags                   = ["netbird-server"]
  create_static_ip             = true
  static_ip_description        = "Static external IPv4 for ${local.netbird_domain}"
}

moved {
  from = google_project_service.apis
  to   = module.vm.google_project_service.apis
}

moved {
  from = google_compute_network.netbird
  to   = module.vm.google_compute_network.vm
}

moved {
  from = google_compute_subnetwork.netbird
  to   = module.vm.google_compute_subnetwork.vm
}

moved {
  from = google_compute_firewall.allow_iap_ssh
  to   = module.vm.google_compute_firewall.allow_iap_ssh
}

moved {
  from = google_compute_address.netbird
  to   = module.vm.google_compute_address.static[0]
}

moved {
  from = google_service_account.netbird
  to   = module.vm.google_service_account.vm
}

moved {
  from = google_secret_manager_secret_iam_member.netbird_sops_age_key_accessor
  to   = module.vm.google_secret_manager_secret_iam_member.sops_age_key_accessor
}

moved {
  from = google_compute_instance.netbird
  to   = module.vm.google_compute_instance.vm
}

resource "google_compute_firewall" "allow_netbird_public" {
  name          = "${var.vm_name}-allow-public"
  network       = module.vm.network_id
  direction     = "INGRESS"
  description   = "Allow HTTPS/ACME (80, 443) and embedded STUN (3478/udp) for NetBird"
  source_ranges = ["0.0.0.0/0"]
  target_tags   = ["netbird-server"]

  allow {
    protocol = "tcp"
    ports    = ["80", "443"]
  }

  allow {
    protocol = "udp"
    ports    = ["3478"]
  }
}

resource "google_secret_manager_secret" "netbird_admin_pat" {
  secret_id = "netbird-admin-pat"

  replication {
    auto {}
  }

  depends_on = [module.vm]
}

resource "google_secret_manager_secret_iam_member" "netbird_admin_pat_adder" {
  project   = var.gcp_project_id
  secret_id = google_secret_manager_secret.netbird_admin_pat.secret_id
  role      = "roles/secretmanager.secretVersionAdder"
  member    = "serviceAccount:${module.vm.service_account_email}"
}

data "cloudflare_zones" "site" {
  name   = var.cloudflare_zone_name
  status = "active"
}

resource "cloudflare_dns_record" "netbird" {
  zone_id = data.cloudflare_zones.site.result[0].id
  name    = local.netbird_domain
  type    = "A"
  content = module.vm.vm_external_ip
  ttl     = 1
  proxied = false
  comment = "Self-hosted NetBird control plane (${var.vm_name})"

  lifecycle {
    precondition {
      condition     = length(data.cloudflare_zones.site.result) == 1
      error_message = "Expected exactly one active Cloudflare zone named ${var.cloudflare_zone_name}."
    }
  }
}

output "vm_name" {
  value = module.vm.vm_name
}

output "vm_zone" {
  value = module.vm.vm_zone
}

output "vm_external_ip" {
  value = module.vm.vm_external_ip
}

output "netbird_url" {
  value = "https://${local.netbird_domain}"
}
