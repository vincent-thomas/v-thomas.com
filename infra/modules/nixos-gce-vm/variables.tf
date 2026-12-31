variable "gcp_project_id" {
  description = "Google Cloud project ID that owns the VM."
  type        = string
  nullable    = false
}

variable "gcp_region" {
  description = "Google Cloud region for the VPC subnet."
  type        = string
  nullable    = false
}

variable "gcp_zone" {
  description = "Google Cloud zone for the GCE instance."
  type        = string
  nullable    = false
}

variable "vm_name" {
  description = "Name of the GCE instance, VPC, subnet, and service account."
  type        = string
  nullable    = false
}

variable "machine_type" {
  description = "GCE machine type."
  type        = string
  nullable    = false
}

variable "boot_disk_size_gb" {
  description = "Boot disk size in GB."
  type        = number
  nullable    = false
}

variable "subnet_cidr" {
  description = "CIDR range for the VM's dedicated subnet."
  type        = string
  nullable    = false
}

variable "network_description" {
  description = "Description for the VM's dedicated VPC."
  type        = string
  nullable    = false
}

variable "service_account_display_name" {
  description = "Display name for the VM runtime service account."
  type        = string
  nullable    = false
}

variable "sops_age_key_secret_id" {
  description = "Secret Manager secret ID storing the VM's SOPS age key."
  type        = string
  nullable    = false
}

variable "extra_tags" {
  description = "Additional network tags to attach to the GCE instance (iap-ssh is always included)."
  type        = list(string)
  default     = []
  nullable    = false
}

variable "create_static_ip" {
  description = "Whether to reserve and attach a static external IPv4 address (false for ephemeral)."
  type        = bool
  default     = false
  nullable    = false
}

variable "static_ip_description" {
  description = "Description for the reserved static external IPv4 address."
  type        = string
  default     = ""
  nullable    = false
}

variable "enable_nested_virtualization" {
  description = "Whether to enable nested KVM virtualization on the instance."
  type        = bool
  default     = false
  nullable    = false
}
