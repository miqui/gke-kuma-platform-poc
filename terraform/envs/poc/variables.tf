variable "project_id" {
  description = "GCP project ID."
  type        = string
}

variable "region" {
  description = "GCP region."
  type        = string
  default     = "us-central1"
}

variable "cluster_name" {
  description = "Cluster name."
  type        = string
  default     = "gke-kuma-poc"
}

variable "master_authorized_networks" {
  description = "CIDRs allowed to reach the control plane."
  type = list(object({
    cidr_block   = string
    display_name = string
  }))
  default = []
}

variable "enable_private_endpoint" {
  description = "Private-only control plane. Helm bootstrap then must run from inside the VPC."
  type        = bool
  default     = true
}

variable "deletion_protection" {
  description = "Cluster deletion protection."
  type        = bool
  default     = true
}

variable "argocd_chart_version" {
  description = "argo-cd Helm chart version."
  type        = string
  default     = "7.8.2"
}

variable "gitops_repo_url" {
  description = "Git repo URL that Argo CD watches (the root ApplicationSet in gitops/ references it)."
  type        = string
  default     = "https://github.com/miqui/gke-kuma-platform-poc.git"
}
