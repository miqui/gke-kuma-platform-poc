# gke-platform: private GKE Autopilot cluster + VPC, secondary ranges and Cloud NAT.
# Standalone: needs only a project with compute + container APIs enabled.

resource "google_compute_network" "vpc" {
  project                 = var.project_id
  name                    = "${var.cluster_name}-vpc"
  auto_create_subnetworks = false
}

# Explicit low-priority deny-all ingress with logging (defence in depth).
# Deliberately minimal: GKE auto-creates its own higher-priority (1000) allow rules
# (gke-<cluster>-* for control-plane/webhook, node/pod/service and LB health-check traffic),
# which win over this priority-65534 deny. Egress is untouched (implied allow + Cloud NAT).
resource "google_compute_firewall" "deny_all_ingress" {
  project     = var.project_id
  name        = "${var.cluster_name}-deny-all-ingress"
  network     = google_compute_network.vpc.name
  description = "Default-deny ingress; GKE-managed rules allow required cluster traffic."
  direction   = "INGRESS"
  priority    = 65534

  source_ranges = ["0.0.0.0/0"]

  deny {
    protocol = "all"
  }

  log_config {
    metadata = "INCLUDE_ALL_METADATA"
  }
}

# Kuma's admission webhooks (Service 443 -> pod 5443, failurePolicy Fail, verified by helm
# template of chart 2.14.7) are called by the GKE control plane. On private clusters GKE's
# auto-created rules only let the control plane reach nodes/pods on 443 and 10250 (GKE docs
# "Adding firewall rules for specific use cases"), so without this rule pod creation in the
# shop-* namespaces fails.
resource "google_compute_firewall" "allow_master_to_kuma_webhook" {
  project     = var.project_id
  name        = "${var.cluster_name}-allow-master-kuma-webhook"
  network     = google_compute_network.vpc.name
  description = "Allow GKE control plane to reach Kuma admission webhooks (tcp/5443)."
  direction   = "INGRESS"
  priority    = 1000

  source_ranges = [var.master_ipv4_cidr_block]

  allow {
    protocol = "tcp"
    ports    = ["5443"]
  }

  log_config {
    metadata = "INCLUDE_ALL_METADATA"
  }
}

resource "google_compute_subnetwork" "nodes" {
  project                  = var.project_id
  name                     = "${var.cluster_name}-nodes"
  region                   = var.region
  network                  = google_compute_network.vpc.id
  ip_cidr_range            = var.subnet_cidr
  private_ip_google_access = true

  secondary_ip_range {
    range_name    = "pods"
    ip_cidr_range = var.pods_cidr
  }
  secondary_ip_range {
    range_name    = "services"
    ip_cidr_range = var.services_cidr
  }

  log_config {
    aggregation_interval = "INTERVAL_10_MIN"
    flow_sampling        = 0.5
    metadata             = "INCLUDE_ALL_METADATA"
  }
}

# Private nodes have no external IP; NAT gives them egress (image pulls, Helm repos).
resource "google_compute_router" "router" {
  project = var.project_id
  name    = "${var.cluster_name}-router"
  region  = var.region
  network = google_compute_network.vpc.id
}

resource "google_compute_router_nat" "nat" {
  project                            = var.project_id
  name                               = "${var.cluster_name}-nat"
  region                             = var.region
  router                             = google_compute_router.router.name
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "ALL_SUBNETWORKS_ALL_IP_RANGES"

  log_config {
    enable = true
    filter = "ERRORS_ONLY"
  }
}

resource "google_container_cluster" "this" {
  # Checkov findings accepted for the POC (reasons are per-check; revisit in the production checklist):
  #checkov:skip=CKV_GCP_12:Autopilot rejects the legacy network_policy block; Dataplane V2 enforces NetworkPolicy
  #checkov:skip=CKV_GCP_61:Intranode visibility is always on with Dataplane V2 on Autopilot; flow logs are a prod item
  #checkov:skip=CKV_GCP_65:RBAC Google Groups needs a Workspace group; not available in the POC
  #checkov:skip=CKV_GCP_66:Binary Authorization is a prod checklist item (needs attestor/policy)
  #checkov:skip=CKV_GCP_69:Autopilot enables the GKE Metadata Server on all nodes and rejects node_config overrides
  project  = var.project_id
  name     = var.cluster_name
  location = var.region

  enable_autopilot = true
  # Required by Kuma init container (NET_ADMIN) on Autopilot; see README caveats.
  allow_net_admin     = true
  deletion_protection = var.deletion_protection
  resource_labels     = var.labels

  network    = google_compute_network.vpc.id
  subnetwork = google_compute_subnetwork.nodes.id

  ip_allocation_policy {
    cluster_secondary_range_name  = "pods"
    services_secondary_range_name = "services"
  }

  private_cluster_config {
    enable_private_nodes    = true
    enable_private_endpoint = var.enable_private_endpoint
    master_ipv4_cidr_block  = var.master_ipv4_cidr_block
  }

  master_authorized_networks_config {
    dynamic "cidr_blocks" {
      for_each = var.master_authorized_networks
      content {
        cidr_block   = cidr_blocks.value.cidr_block
        display_name = cidr_blocks.value.display_name
      }
    }
  }

  master_auth {
    client_certificate_config {
      issue_client_certificate = false
    }
  }

  workload_identity_config {
    workload_pool = "${var.project_id}.svc.id.goog"
  }

  release_channel {
    channel = var.release_channel
  }
}
