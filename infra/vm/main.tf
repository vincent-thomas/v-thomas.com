terraform {
  required_version = "~> 1.16.0"

  backend "gcs" {
    prefix = "vm"
  }

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 8.12.0"
    }
    netbird = {
      source  = "netbirdio/netbird"
      version = "~> 0.0.11"
    }
  }
}

provider "google" {
  project = var.gcp_project_id
  region  = var.gcp_region
  zone    = var.gcp_zone
}

locals {
  infra_config           = jsondecode(file("${path.module}/../config.json"))
  netbird_management_url = "https://${local.infra_config.netbird_domain}"
  rex_port               = local.infra_config.rex_port

  netbird_peers = {
    vm = {
      name           = var.vm_name
      secret_id      = "netbird-setup-key"
      expiry_seconds = 7776000 # 90 days
      usage_limit    = 0
    }
    vt_mbp = {
      name           = "vt-mbp"
      secret_id      = "netbird-setup-key-vt-mbp"
      expiry_seconds = 2592000 # 30 days
      usage_limit    = 1
    }
    vt_phone = {
      name           = "vt-phone"
      secret_id      = "netbird-setup-key-vt-phone"
      expiry_seconds = 2592000 # 30 days
      usage_limit    = 1
    }
  }
}

provider "netbird" {
  management_url = local.netbird_management_url
}

variable "gcp_project_id" {
  description = "Google Cloud project ID that owns the NixOS VM."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", var.gcp_project_id))
    error_message = "The GCP project ID must be 6-30 characters of lowercase letters, digits, and hyphens, starting with a letter and ending with a letter or digit."
  }
}

variable "gcp_region" {
  description = "Google Cloud region for the NixOS VM VPC."
  type        = string
  default     = "europe-west1"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z]+-[a-z]+[0-9]+$", var.gcp_region))
    error_message = "The GCP region must be a valid region identifier, such as europe-west1 or us-central1."
  }
}

variable "gcp_zone" {
  description = "Google Cloud zone for the NixOS VM."
  type        = string
  default     = "europe-west1-b"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z]+-[a-z]+[0-9]+-[a-z]$", var.gcp_zone))
    error_message = "The GCP zone must be a valid zone identifier, such as europe-west1-b."
  }
}

variable "vm_name" {
  description = "Name of the NixOS GCE instance, service account, and NetBird group."
  type        = string
  default     = "nixos-vm"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z](?:[a-z0-9-]{0,28}[a-z0-9])?$", var.vm_name))
    error_message = "The VM name must be 1-30 characters of lowercase letters, digits, and hyphens, starting with a letter and ending with a letter or digit."
  }
}

variable "machine_type" {
  description = "GCE machine type for the NixOS VM."
  type        = string
  default     = "n2-standard-2"
  nullable    = false
}

variable "boot_disk_size_gb" {
  description = "Boot disk size in GB for the NixOS VM."
  type        = number
  default     = 30
  nullable    = false

  validation {
    condition     = var.boot_disk_size_gb >= 10 && floor(var.boot_disk_size_gb) == var.boot_disk_size_gb
    error_message = "boot_disk_size_gb must be an integer greater than or equal to 10."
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

resource "google_compute_network" "vm" {
  name                    = "${var.vm_name}-net"
  auto_create_subnetworks = false
  description             = "Dedicated VPC for ${var.vm_name} (no public ingress ports)"

  depends_on = [google_project_service.apis["compute.googleapis.com"]]
}

resource "google_compute_subnetwork" "vm" {
  name                     = "${var.vm_name}-subnet"
  ip_cidr_range            = "10.20.0.0/24"
  region                   = var.gcp_region
  network                  = google_compute_network.vm.id
  private_ip_google_access = true
}

resource "google_compute_firewall" "allow_iap_ssh" {
  name          = "${var.vm_name}-allow-iap-ssh"
  network       = google_compute_network.vm.id
  direction     = "INGRESS"
  description   = "Allow SSH exclusively from GCP IAP TCP forwarding range"
  source_ranges = ["35.235.240.0/20"]
  target_tags   = ["iap-ssh"]

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }
}

resource "google_service_account" "vm" {
  account_id   = var.vm_name
  display_name = "${var.vm_name} NixOS VM runtime"

  depends_on = [google_project_service.apis["iam.googleapis.com"]]
}

resource "netbird_group" "peer" {
  for_each = local.netbird_peers
  name     = each.value.name

  lifecycle {
    ignore_changes = [peers]
  }
}

resource "netbird_policy" "vm_access" {
  name    = "${var.vm_name}-access"
  enabled = true

  rule {
    name          = "Allow SSH and Rex from vt-mbp and vt-phone to ${var.vm_name}"
    action        = "accept"
    enabled       = true
    bidirectional = false
    protocol      = "tcp"
    ports         = ["22", tostring(local.rex_port)]
    sources = [
      netbird_group.peer["vt_mbp"].id,
      netbird_group.peer["vt_phone"].id,
    ]
    destinations = [netbird_group.peer["vm"].id]
  }
}

resource "netbird_policy" "vt_phone_to_vt_mbp_rex" {
  name    = "vt-phone-to-vt-mbp-rex"
  enabled = true

  rule {
    name          = "Allow Rex from vt-phone to vt-mbp"
    action        = "accept"
    enabled       = true
    bidirectional = false
    protocol      = "tcp"
    ports         = [tostring(local.rex_port)]
    sources       = [netbird_group.peer["vt_phone"].id]
    destinations  = [netbird_group.peer["vt_mbp"].id]
  }
}

resource "netbird_setup_key" "peer" {
  for_each       = local.netbird_peers
  name           = each.value.name
  type           = "reusable"
  expiry_seconds = each.value.expiry_seconds
  auto_groups    = [netbird_group.peer[each.key].id]
  ephemeral      = false
  revoked        = false
  usage_limit    = each.value.usage_limit
}

resource "google_secret_manager_secret" "netbird_setup_key" {
  for_each  = local.netbird_peers
  secret_id = each.value.secret_id

  replication {
    auto {}
  }

  depends_on = [google_project_service.apis["secretmanager.googleapis.com"]]
}

resource "google_secret_manager_secret_version" "netbird_setup_key" {
  for_each    = local.netbird_peers
  secret      = google_secret_manager_secret.netbird_setup_key[each.key].id
  secret_data = netbird_setup_key.peer[each.key].key
}

moved {
  from = netbird_group.vm
  to   = netbird_group.peer["vm"]
}

moved {
  from = netbird_group.vt_mbp
  to   = netbird_group.peer["vt_mbp"]
}

moved {
  from = netbird_group.vt_phone
  to   = netbird_group.peer["vt_phone"]
}

moved {
  from = netbird_setup_key.vm
  to   = netbird_setup_key.peer["vm"]
}

moved {
  from = netbird_setup_key.vt_mbp
  to   = netbird_setup_key.peer["vt_mbp"]
}

moved {
  from = netbird_setup_key.vt_phone
  to   = netbird_setup_key.peer["vt_phone"]
}

moved {
  from = google_secret_manager_secret.netbird_setup_key
  to   = google_secret_manager_secret.netbird_setup_key["vm"]
}

moved {
  from = google_secret_manager_secret.netbird_setup_key_vt_mbp
  to   = google_secret_manager_secret.netbird_setup_key["vt_mbp"]
}

moved {
  from = google_secret_manager_secret.netbird_setup_key_vt_phone
  to   = google_secret_manager_secret.netbird_setup_key["vt_phone"]
}

moved {
  from = google_secret_manager_secret_version.netbird_setup_key
  to   = google_secret_manager_secret_version.netbird_setup_key["vm"]
}

moved {
  from = google_secret_manager_secret_version.netbird_setup_key_vt_mbp
  to   = google_secret_manager_secret_version.netbird_setup_key["vt_mbp"]
}

moved {
  from = google_secret_manager_secret_version.netbird_setup_key_vt_phone
  to   = google_secret_manager_secret_version.netbird_setup_key["vt_phone"]
}

resource "google_secret_manager_secret_iam_member" "vm_netbird_secret_accessor" {
  project   = var.gcp_project_id
  secret_id = google_secret_manager_secret.netbird_setup_key["vm"].secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.vm.email}"
}

data "google_secret_manager_secret" "sops_age_key" {
  secret_id = "nixos-vm-sops-age-key"

  depends_on = [google_project_service.apis["secretmanager.googleapis.com"]]
}

resource "google_secret_manager_secret_iam_member" "vm_sops_age_key_accessor" {
  project   = var.gcp_project_id
  secret_id = data.google_secret_manager_secret.sops_age_key.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.vm.email}"
}

resource "google_compute_instance" "vm" {
  name                      = var.vm_name
  machine_type              = var.machine_type
  zone                      = var.gcp_zone
  tags                      = ["iap-ssh"]
  allow_stopping_for_update = true

  boot_disk {
    initialize_params {
      image = "debian-cloud/debian-12" # Wiped & replaced with NixOS by scripts/vm-deploy.sh
      size  = var.boot_disk_size_gb
      type  = "pd-balanced"
    }
  }

  network_interface {
    subnetwork = google_compute_subnetwork.vm.id
    access_config {} # Ephemeral external IPv4 ($0 when stopped)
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

  advanced_machine_features {
    enable_nested_virtualization = true
  }

  service_account {
    email  = google_service_account.vm.email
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

output "vm_name" {
  value = google_compute_instance.vm.name
}

output "vm_zone" {
  value = google_compute_instance.vm.zone
}

output "vm_external_ip" {
  value = try(google_compute_instance.vm.network_interface[0].access_config[0].nat_ip, null)
}
