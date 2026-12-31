output "vm_name" {
  value = google_compute_instance.vm.name
}

output "vm_zone" {
  value = google_compute_instance.vm.zone
}

output "vm_external_ip" {
  value = var.create_static_ip ? google_compute_address.static[0].address : try(google_compute_instance.vm.network_interface[0].access_config[0].nat_ip, null)
}

output "network_id" {
  value = google_compute_network.vm.id
}

output "service_account_email" {
  value = google_service_account.vm.email
}
