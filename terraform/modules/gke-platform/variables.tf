variable "project_id" {
  description = "GCP project ID."
  type        = string
}

variable "region" {
  description = "Region for the regional Autopilot cluster and subnet."
  type        = string
  default     = "us-central1"
}

variable "cluster_name" {
  description = "Cluster name; also used as prefix for network resources."
  type        = string
  default     = "gke-kuma-poc"
}

variable "release_channel" {
  description = "GKE release channel: RAPID, REGULAR or STABLE."
  type        = string
  default     = "REGULAR"
  validation {
    condition     = contains(["RAPID", "REGULAR", "STABLE"], var.release_channel)
    error_message = "release_channel must be RAPID, REGULAR or STABLE."
  }
}

variable "deletion_protection" {
  description = "Protect the cluster from accidental deletion. Set false for POC teardown."
  type        = bool
  default     = true
}

variable "enable_private_endpoint" {
  description = "Disable the public control-plane endpoint. Reach the API from inside the VPC (or via a bastion/IAP)."
  type        = bool
  default     = true
}

variable "master_authorized_networks" {
  description = "CIDRs allowed to reach the control plane. Empty = only the VPC's own ranges via the private endpoint."
  type = list(object({
    cidr_block   = string
    display_name = string
  }))
  default = []
}

variable "master_ipv4_cidr_block" {
  description = "/28 for the control plane peering network."
  type        = string
  default     = "172.16.0.0/28"
}

variable "subnet_cidr" {
  description = "Primary node subnet CIDR."
  type        = string
  default     = "10.10.0.0/20"
}

variable "pods_cidr" {
  description = "Secondary range for Pods."
  type        = string
  default     = "10.20.0.0/16"
}

variable "services_cidr" {
  description = "Secondary range for Services."
  type        = string
  default     = "10.30.0.0/20"
}

variable "labels" {
  description = "Labels applied to the cluster. Must include env, owner and managed-by (enforced by policy/)."
  type        = map(string)
  default = {
    env        = "poc"
    owner      = "platform"
    managed-by = "terraform"
  }
}
