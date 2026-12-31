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

provider "netbird" {
  management_url = var.netbird_management_url
}

variable "netbird_management_url" {
  type    = string
  default = "https://netbird.h.v-thomas.com"
}

variable "gcp_project_id" {
  type = string
}

variable "gcp_region" {
  type    = string
  default = "europe-west1"
}

variable "gcp_zone" {
  type    = string
  default = "europe-west1-b"
}

variable "vm_name" {
  type    = string
  default = "nixos-vm"
}

variable "machine_type" {
  type    = string
  default = "n2-standard-2"
}

variable "boot_disk_size_gb" {
  type    = number
  default = 30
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

resource "netbird_group" "vm" {
  name = var.vm_name

  lifecycle {
    ignore_changes = [peers]
  }
}

resource "netbird_group" "vt_phone" {
  name = "vt-phone"

  lifecycle {
    ignore_changes = [peers]
  }
}

resource "netbird_group" "vt_mbp" {
  name = "vt-mbp"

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
    ports         = ["22", "7297"]
    sources = [
      netbird_group.vt_mbp.id,
      netbird_group.vt_phone.id,
    ]
    destinations = [netbird_group.vm.id]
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
    ports         = ["7297"]
    sources       = [netbird_group.vt_phone.id]
    destinations  = [netbird_group.vt_mbp.id]
  }
}

resource "netbird_setup_key" "vm" {
  name           = var.vm_name
  type           = "reusable"
  expiry_seconds = 7776000 # 90 days
  auto_groups    = [netbird_group.vm.id]
  ephemeral      = false
  revoked        = false
  usage_limit    = 0
}

resource "netbird_setup_key" "vt_mbp" {
  name           = "vt-mbp"
  type           = "reusable"
  expiry_seconds = 2592000 # 30 days
  auto_groups    = [netbird_group.vt_mbp.id]
  ephemeral      = false
  revoked        = false
  usage_limit    = 1
}

resource "netbird_setup_key" "vt_phone" {
  name           = "vt-phone"
  type           = "reusable"
  expiry_seconds = 2592000 # 30 days
  auto_groups    = [netbird_group.vt_phone.id]
  ephemeral      = false
  revoked        = false
  usage_limit    = 1
}

resource "google_secret_manager_secret" "netbird_setup_key" {
  secret_id = "netbird-setup-key"

  replication {
    auto {}
  }

  depends_on = [google_project_service.apis["secretmanager.googleapis.com"]]
}

resource "google_secret_manager_secret_version" "netbird_setup_key" {
  secret      = google_secret_manager_secret.netbird_setup_key.id
  secret_data = netbird_setup_key.vm.key
}

resource "google_secret_manager_secret" "netbird_setup_key_vt_mbp" {
  secret_id = "netbird-setup-key-vt-mbp"

  replication {
    auto {}
  }

  depends_on = [google_project_service.apis["secretmanager.googleapis.com"]]
}

resource "google_secret_manager_secret_version" "netbird_setup_key_vt_mbp" {
  secret      = google_secret_manager_secret.netbird_setup_key_vt_mbp.id
  secret_data = netbird_setup_key.vt_mbp.key
}

resource "google_secret_manager_secret" "netbird_setup_key_vt_phone" {
  secret_id = "netbird-setup-key-vt-phone"

  replication {
    auto {}
  }

  depends_on = [google_project_service.apis["secretmanager.googleapis.com"]]
}

resource "google_secret_manager_secret_version" "netbird_setup_key_vt_phone" {
  secret      = google_secret_manager_secret.netbird_setup_key_vt_phone.id
  secret_data = netbird_setup_key.vt_phone.key
}

resource "google_secret_manager_secret_iam_member" "vm_netbird_secret_accessor" {
  project   = var.gcp_project_id
  secret_id = google_secret_manager_secret.netbird_setup_key.secret_id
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
