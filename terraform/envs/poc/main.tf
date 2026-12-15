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

  # Since Argo CD 1.8 child Applications have no health assessment, so sync waves inside the
  # `mesh` parent (cert-manager 0 -> kuma 1 -> demo-app 2) would not wait for readiness
  # without this. Demo pods created before Kuma's injector is up get no sidecar.
  # Lua is Argo CD's documented app-of-apps health check.
  values = [yamlencode({
    configs = {
      cm = {
        "resource.customizations.health.argoproj.io_Application" = <<-LUA
          hs = {}
          hs.status = "Progressing"
          hs.message = ""
          if obj.status ~= nil then
            if obj.status.health ~= nil then
              hs.status = obj.status.health.status
              if obj.status.health.message ~= nil then
                hs.message = obj.status.health.message
              end
            end
          end
          return hs
        LUA
      }
    }
  })]
}
