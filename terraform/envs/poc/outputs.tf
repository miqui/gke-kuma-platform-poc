output "cluster_name" {
  value = module.gke_platform.cluster_name
}

output "cluster_location" {
  value = module.gke_platform.cluster_location
}

output "workload_pool" {
  value = module.gke_platform.workload_pool
}

output "gitops_repo_url" {
  description = "Repo URL Argo CD should watch (must match gitops/root-applicationset.yaml)."
  value       = var.gitops_repo_url
}
