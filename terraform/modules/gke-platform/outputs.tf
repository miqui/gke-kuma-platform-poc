output "cluster_name" {
  value = google_container_cluster.this.name
}

output "cluster_location" {
  value = google_container_cluster.this.location
}

output "cluster_endpoint" {
  description = "Control-plane endpoint (private IP when enable_private_endpoint=true)."
  value       = var.enable_private_endpoint ? google_container_cluster.this.private_cluster_config[0].private_endpoint : google_container_cluster.this.endpoint
  sensitive   = true
}

output "cluster_ca_certificate" {
  value     = google_container_cluster.this.master_auth[0].cluster_ca_certificate
  sensitive = true
}

output "workload_pool" {
  value = google_container_cluster.this.workload_identity_config[0].workload_pool
}

output "network_id" {
  value = google_compute_network.vpc.id
}

output "subnetwork_id" {
  value = google_compute_subnetwork.nodes.id
}
