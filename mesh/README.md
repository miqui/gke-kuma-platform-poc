# mesh/ — Kuma (OSS upstream of Kong Mesh) on GKE Autopilot

NOTHING HERE HAS BEEN APPLIED TO A CLUSTER. Only offline validation (kubeconform, helm template).

Layout (one subdir per app, matching the Argo CD ApplicationSet):
- `cert-manager/` kustomization -> Application (jetstack chart, pinned) + Application `cert-manager-config` (-> `config/`, wave 1)
- `kuma/`         kustomization -> Application (kumahq chart 2.14.7) + Application `kuma-config` (-> `config/`, wave 1)
- `demo-app/`     plain manifests: shop-frontend / shop-backend / redis, plus `application.yaml` (wave 2)
- `broken-cases/` deliberately broken manifests for the runbook. NOT for auto-sync:
  excluded by the root ApplicationSet (`directory.exclude`).

The two `*-config` Applications point at `https://github.com/miqui/gke-kuma-platform-poc.git` (the repo has no remote yet).
Sync waves: cert-manager (+config) 0, kuma (+config) 1, demo-app 2.
Each app dir has a `kustomization.yaml` so Argo CD treats it as Kustomize and does not apply `config/` twice.
Helm values are inline (`valuesObject`) in each `application.yaml`.

Pinned: cert-manager v1.21.3, kuma chart/app 2.14.7 (2.x API; 3.0 removed Mesh.mtls / from-style MTP).
