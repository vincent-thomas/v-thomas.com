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
  description             = var.network_description

  depends_on = [google_project_service.apis["compute.googleapis.com"]]
}

resource "google_compute_subnetwork" "vm" {
  name                     = "${var.vm_name}-subnet"
  ip_cidr_range            = var.subnet_cidr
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
  display_name = var.service_account_display_name

  depends_on = [google_project_service.apis["iam.googleapis.com"]]
}

data "google_secret_manager_secret" "sops_age_key" {
  secret_id = var.sops_age_key_secret_id

  depends_on = [google_project_service.apis["secretmanager.googleapis.com"]]
}

resource "google_secret_manager_secret_iam_member" "sops_age_key_accessor" {
  project   = var.gcp_project_id
  secret_id = data.google_secret_manager_secret.sops_age_key.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.vm.email}"
}

resource "google_compute_address" "static" {
  count       = var.create_static_ip ? 1 : 0
  name        = "${var.vm_name}-ip"
  region      = var.gcp_region
  description = var.static_ip_description

  depends_on = [google_project_service.apis["compute.googleapis.com"]]
}

resource "google_compute_instance" "vm" {
  name                      = var.vm_name
  machine_type              = var.machine_type
  zone                      = var.gcp_zone
  tags                      = concat(["iap-ssh"], var.extra_tags)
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
    access_config {
      nat_ip = var.create_static_ip ? google_compute_address.static[0].address : null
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

  dynamic "advanced_machine_features" {
    for_each = var.enable_nested_virtualization ? [1] : []
    content {
      enable_nested_virtualization = true
    }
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
