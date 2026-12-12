provider "google" {
  project = var.project_id
  region  = var.region
}

data "google_client_config" "default" {}

module "gke_platform" {
  source = "../../modules/gke-platform"

  project_id                 = var.project_id
  region                     = var.region
  cluster_name               = var.cluster_name
  master_authorized_networks = var.master_authorized_networks
  enable_private_endpoint    = var.enable_private_endpoint
  deletion_protection        = var.deletion_protection
}

provider "helm" {
  kubernetes {
    host                   = "https://${module.gke_platform.cluster_endpoint}"
    token                  = data.google_client_config.default.access_token
    cluster_ca_certificate = base64decode(module.gke_platform.cluster_ca_certificate)
  }
}

# Argo CD bootstrap. After install, apply gitops/root-applicationset.yaml once
# (kubectl apply) and Argo CD manages everything under mesh/ and observability/.
resource "helm_release" "argocd" {
  name             = "argocd"
  namespace        = "argocd"
  create_namespace = true
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = var.argocd_chart_version
  wait             = true
  timeout          = 600
}
