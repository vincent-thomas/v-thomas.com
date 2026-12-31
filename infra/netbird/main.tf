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

variable "netbird_domain" {
  description = "Fully qualified domain name for the self-hosted NetBird control plane."
  type        = string
  default     = "netbird.h.v-thomas.com"
  nullable    = false

  validation {
    condition     = can(regex("^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,63}$", var.netbird_domain))
    error_message = "The NetBird domain must be a lowercase fully qualified domain name."
  }
}

resource "google_project_service" "apis" {
  for_each = toset([
    "compute.googleapis.com",
    "iam.googleapis.com",
    "iap.googleapis.com",
    "oslogin.googleapis.com",
    "secretmanager.googleapis.com",
  ])

  project            = var.gcp_project_id
  service            = each.value
  disable_on_destroy = false
}

resource "google_compute_network" "netbird" {
  name                    = "${var.vm_name}-net"
  auto_create_subnetworks = false
  description             = "Dedicated VPC for self-hosted NetBird control plane (${var.vm_name})"

  depends_on = [google_project_service.apis["compute.googleapis.com"]]
}

resource "google_compute_subnetwork" "netbird" {
  name                     = "${var.vm_name}-subnet"
  ip_cidr_range            = "10.21.0.0/24"
  region                   = var.gcp_region
  network                  = google_compute_network.netbird.id
  private_ip_google_access = true
}

resource "google_compute_firewall" "allow_iap_ssh" {
  name          = "${var.vm_name}-allow-iap-ssh"
  network       = google_compute_network.netbird.id
  direction     = "INGRESS"
  description   = "Allow SSH exclusively from GCP IAP TCP forwarding range"
  source_ranges = ["35.235.240.0/20"]
  target_tags   = ["iap-ssh"]

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }
}

resource "google_compute_firewall" "allow_netbird_public" {
  name          = "${var.vm_name}-allow-public"
  network       = google_compute_network.netbird.id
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

resource "google_compute_address" "netbird" {
  name        = "${var.vm_name}-ip"
  region      = var.gcp_region
  description = "Static external IPv4 for ${var.netbird_domain}"

  depends_on = [google_project_service.apis["compute.googleapis.com"]]
}

resource "google_service_account" "netbird" {
  account_id   = var.vm_name
  display_name = "${var.vm_name} self-hosted NetBird runtime"

  depends_on = [google_project_service.apis["iam.googleapis.com"]]
}

data "google_secret_manager_secret" "sops_age_key" {
  secret_id = "netbird-vm-sops-age-key"

  depends_on = [google_project_service.apis["secretmanager.googleapis.com"]]
}

resource "google_secret_manager_secret_iam_member" "netbird_sops_age_key_accessor" {
  project   = var.gcp_project_id
  secret_id = data.google_secret_manager_secret.sops_age_key.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.netbird.email}"
}

resource "google_secret_manager_secret" "netbird_admin_pat" {
  secret_id = "netbird-admin-pat"

  replication {
    auto {}
  }

  depends_on = [google_project_service.apis["secretmanager.googleapis.com"]]
}

resource "google_secret_manager_secret_iam_member" "netbird_admin_pat_adder" {
  project   = var.gcp_project_id
  secret_id = google_secret_manager_secret.netbird_admin_pat.secret_id
  role      = "roles/secretmanager.secretVersionAdder"
  member    = "serviceAccount:${google_service_account.netbird.email}"
}

resource "google_compute_instance" "netbird" {
  name                      = var.vm_name
  machine_type              = var.machine_type
  zone                      = var.gcp_zone
  tags                      = ["iap-ssh", "netbird-server"]
  allow_stopping_for_update = true

  boot_disk {
    initialize_params {
      image = "debian-cloud/debian-12" # Wiped & replaced with NixOS by scripts/vm-deploy.sh
      size  = var.boot_disk_size_gb
      type  = "pd-balanced"
    }
  }

  network_interface {
    subnetwork = google_compute_subnetwork.netbird.id
    access_config {
      nat_ip = google_compute_address.netbird.address
    }
  }

  metadata = {
    enable-oslogin     = "TRUE"
    serial-port-enable = "TRUE"
  }

  shielded_instance_config {
    enable_secure_boot          = false
    enable_vtpm                 = true
    enable_integrity_monitoring = true
  }

  service_account {
    email  = google_service_account.netbird.email
    scopes = ["https://www.googleapis.com/auth/cloud-platform"]
  }

  lifecycle {
    ignore_changes = [boot_disk[0].initialize_params]
  }

  depends_on = [
    google_project_service.apis["compute.googleapis.com"],
    google_project_service.apis["iap.googleapis.com"],
    google_project_service.apis["oslogin.googleapis.com"],
  ]
}

data "cloudflare_zones" "site" {
  name   = var.cloudflare_zone_name
  status = "active"
}

resource "cloudflare_dns_record" "netbird" {
  zone_id = data.cloudflare_zones.site.result[0].id
  name    = var.netbird_domain
  type    = "A"
  content = google_compute_address.netbird.address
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
  value = google_compute_instance.netbird.name
}

output "vm_zone" {
  value = google_compute_instance.netbird.zone
}

output "vm_external_ip" {
  value = google_compute_address.netbird.address
}

output "netbird_url" {
  value = "https://${var.netbird_domain}"
}
