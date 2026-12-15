# gke-kuma-platform-poc

> **Status: built, statically checked only; not applied to GKE.**
> Nothing in this repo has been deployed. No `terraform apply`, no Argo CD sync, no `kubectl` against a cluster has been run.
> Metric names, Kuma policy admission, Autopilot compatibility and the Argo CD directory-include behaviour are unverified.

## Purpose

A proof-of-concept platform on a **private GKE Autopilot** cluster: a service mesh with mutual TLS, a demo app, SLO-based alerting and
an OSS observability stack, delivered by Terraform + Argo CD (GitOps).

### Mapping to the commercial stack it replaces

| Commercial | This POC | Notes |
|---|---|---|
| Kong Mesh | **Kuma** (OSS upstream, chart 2.14.7) | mTLS STRICT, MeshTrafficPermission default-deny. Kong Mesh-only features (enterprise RBAC, OPA, FIPS, support) are not replicated. |
| Datadog metrics/dashboards/monitors | kube-prometheus-stack (Prometheus, Alertmanager, Grafana) | dashboards + burn-rate rules in `observability/kube-prometheus-stack/manifests` |
| Datadog logs | Loki (single binary, PVC) | |
| Datadog APM | Tempo (single binary, PVC) + OpenTelemetry Collector | Kuma MeshTrace/MeshAccessLog -> OTLP |
| Datadog SLOs | Pyrra (CRD from upstream, manifests in this repo) | `observability/pyrra` |

## Architecture

![Architecture](docs/architecture.png)

Source: `docs/architecture.drawio`. Re-export:
`/opt/homebrew/bin/drawio -x -f png -s 2 -o docs/architecture.png docs/architecture.drawio`

## Repo layout

```
terraform/modules/gke-platform   VPC, subnet, Cloud Router/NAT, private Autopilot cluster
terraform/envs/poc               env root: module + Argo CD helm_release (lock file committed)
gitops/root-applicationset.yaml  app-of-apps: parents "mesh" (wave 0) and "observability" (wave 10)
mesh/                            cert-manager (wave 0), kuma (1), demo-app (2); broken-cases/ (manual only, excluded)
observability/                   kube-prometheus-stack 10, loki/tempo 11, otel-collector 12, pyrra 13, kuma-policies 14
policy/gke.rego                  conftest rules for terraform plan JSON; policy/testdata/ = pass/fail fixture plans
docs/                            architecture diagram, SLO spec, mTLS debugging runbook
.github/workflows/ci.yml         jobs: lint, security, secrets (on every pull_request and push to main)
```

The root ApplicationSet only loads `*/application.yaml` under `mesh/` and `observability/` and excludes `broken-cases/**`.

## Prerequisites

Terraform >= 1.8 (CI pins 1.12.2; local checks ran on 1.16.2), helm, kubeconform, conftest, tflint, checkov, betterleaks,
drawio (for the diagram), `gcloud`, `kubectl`, a GCP project with billing, and a host that can reach the private control plane (see below).

## Autopilot caveats

- **Kuma version.** Pinned to chart 2.14.7 because the manifests use the 2.x API; Kuma 3.0 removed `Mesh.mtls` and `from`-style MeshTrafficPermission
  (and silently runs plaintext). Migration to MeshIdentity/MeshTrust is a follow-up.
- **Kuma CNI / NET_ADMIN (unverified).** CNI is disabled by default (`cni.enabled: false` in `mesh/kuma/application.yaml`): Kuma's documented GKE Autopilot
  path is the `kuma-init` container with NET_ADMIN, enabled by the cluster's `allow-net-admin` workload policy. The module sets `allow_net_admin = true`
  (passes `terraform validate`, never applied). The CNI DaemonSet needs hostPath mounts and a root container, which Autopilot may reject; it is the untested alternative.
- **Control-plane access.** `enable_private_endpoint` defaults to `true`, and Terraform's Helm provider (Argo CD install) runs from wherever terraform runs.
  For the first test from a laptop, `terraform.tfvars.example` shows `enable_private_endpoint = false` with `master_authorized_networks` set to only your own
  public IP as a /32; `policy/gke.rego` would deny that on a real plan, so it is an accepted POC-test exception. The private-endpoint alternative needs a
  bastion / IAP tunnel (not in this repo) and the caller's range in `master_authorized_networks`.
- Observability disables node-exporter and control-plane scrapes (not possible on Autopilot); see `observability/README.md`.
- Grafana admin Secret and Alertmanager receivers are not in the repo and must be created out-of-band (no paging/Slack routing is configured).
- Mesh CA: cert-manager output is re-published for Kuma's `provided` CA by a CronJob (`mesh/kuma/config/ca-sync.yaml`), which is POC glue, not an official integration; verified on kind 2026-12-15 (see A2), not on GKE.

## Production checklist

- [ ] Apply and verify on a real cluster (Autopilot CNI/NET_ADMIN, Kuma admission of all policies, Argo include glob).
- [ ] Remote Terraform state (GCS backend with locking); no local state.
- [ ] Loki/Tempo on object storage (GCS via Workload Identity) and distributed/simple-scalable modes; the POC uses single-binary + PVC.
- [ ] Workload Identity bindings (the pool is enabled, no GSAs are bound).
- [ ] Alertmanager receivers, on-call routing, Grafana auth/SSO via external secrets.
- [ ] Binary Authorization, RBAC Google Groups, VPC flow logs (checkov skips in `modules/gke-platform/main.tf` list the reasons).
- [ ] Migrate to the Kuma 3.0 identity model (MeshIdentity/MeshTrust, SPIFFE-based MeshTrafficPermission rules, MeshOpenTelemetryBackend) and upgrade the chart.
- [ ] Replace the CronJob CA sync with a supported CA integration; plan CA rotation.
- [ ] Pin Argo `targetRevision`s to tags/SHAs, use a dedicated AppProject instead of `default`.
- [ ] Confirm real Envoy/Kuma metric labels before trusting SLO numbers; `deletion_protection = true`.
- [x] Repo published at https://github.com/miqui/gke-kuma-platform-poc with branch protection on `main` (PR required; `lint`, `security`, `secrets` checks).

## Run manually

### A. Static checks. EXECUTED locally (2026-12-12); real output shown

```bash
terraform fmt -check -recursive terraform            # exit 0, no output
for d in terraform/modules/gke-platform terraform/envs/poc; do
  terraform -chdir=$d init -backend=false -input=false && terraform -chdir=$d validate
done
# -> "Success! The configuration is valid." (both)

(cd terraform && tflint --init && tflint --recursive)  # exit 0, no issues
checkov -d terraform --framework terraform --compact --quiet
# -> Passed checks: 15, Failed checks: 0, Skipped checks: 5   (checkov 3.4.14; skips are inline with reasons)

kubeconform -strict -ignore-missing-schemas -summary -ignore-filename-pattern '(^|/)values\.yaml$' \
  -schema-location default \
  -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json' \
  gitops mesh observability
# -> Summary: 63 resources found in 31 files - Valid: 54, Invalid: 0, Errors: 0, Skipped: 9   (kubeconform 0.8.0)

helm repo add kuma https://kumahq.github.io/charts && helm repo add jetstack https://charts.jetstack.io && helm repo update
helm template kuma kuma/kuma --version 2.14.7 -n kuma-system | grep -c '^kind:'                     # 26 (run 2026-12-15; replaces the earlier 3.0.1 run)
helm template cert-manager jetstack/cert-manager --version v1.21.3 -n cert-manager \
  --set crds.enabled=true | grep -c '^kind:'                                                         # 50

conftest test policy/testdata/plan-pass.json -p policy
# -> 5 tests, 5 passed, 0 warnings, 0 failures, 0 exceptions
conftest test policy/testdata/plan-fail.json -p policy     # expected to FAIL (exit 1)
# -> 6 tests, 0 passed, 6 failures (private nodes, private endpoint, 0.0.0.0/0, workload identity, 2 missing labels)

betterleaks dir .        # `betterleaks .` errors; the `dir` subcommand is required
# -> INF scanned ~139284 bytes (139.28 KB) ... INF no leaks found   (betterleaks 1.7.3 and 1.10.1)
```

The other outputs above were recorded on 2026-12-12 and predate the 2026-12-15 fixes; CI re-runs them.

`terraform plan` was **not** run (needs GCP credentials). The conftest fixtures are hand-written JSON in the shape of `terraform show -json`;
they test the policy, not a real plan.

### A2. Local admission + mesh check on kind. EXECUTED 2026-12-15

Run against Kuma 2.14.7 on a local kind cluster, **not GKE**: no Autopilot, no Argo CD, no prometheus-operator. Only the commands below were run.

```bash
kind create cluster --name kuma-validate                 # kind v0.32.0, docker 29.7.2
helm pull kuma --repo https://kumahq.github.io/charts --version 2.14.7 --untar
helm install kuma ./kuma -n kuma-system --create-namespace \
  --set controlPlane.envVars.KUMA_DEFAULTS_SKIP_MESH_CREATION=true --wait
helm install cert-manager cert-manager --repo https://charts.jetstack.io --version v1.21.3 \
  -n cert-manager --create-namespace --set crds.enabled=true --wait
kubectl apply --dry-run=server -f mesh/kuma/config/mesh.yaml        # before CA secrets exist
# -> The Mesh "default" is invalid: spec.mtls.backends[0].conf.cert: could not load data: resource not found (why the bootstrap hook exists)
kubectl apply -f mesh/cert-manager/config/issuers.yaml              # Certificates poc-root-ca, kuma-mesh-ca: READY True
kubectl apply -f mesh/kuma/config/ca-sync.yaml && kubectl -n kuma-system create job --from=cronjob/kuma-ca-sync ca-sync-now
# -> job complete; secrets kuma-mesh-ca-cert / kuma-mesh-ca-key created, type system.kuma.io/secret
kubectl apply -f mesh/kuma/config/mesh.yaml                         # -> mesh.kuma.io/default created
kubectl apply --dry-run=server -f mesh/kuma/config/policies.yaml    # -> 5 created (server dry run); warnings: `from` and MeshSubset deprecated, removed in 3.0
for f in observability/kuma-policies/mesh*.yaml; do kubectl apply --dry-run=server -f $f; done
# -> MeshAccessLog, MeshMetric, MeshTrace created (server dry run); warning: openTelemetry.endpoint deprecated
kubectl apply -f mesh/kuma/config/policies.yaml                     # -> 5 created
kubectl apply -k mesh/demo-app
# -> every pod stuck in Init:CreateContainerConfigError: "container's runAsUser breaks non-root policy ... container: kuma-init"
#    (fixed: runAs* moved to container level; checked by applying a patched copy -> all pods 2/2 Running)
kubectl -n shop-frontend exec deploy/frontend -c nginx -- wget -qO- http://127.0.0.1:8080/api/
# -> HTTP/1.1 426 Upgrade Required   (fixed: proxy_http_version 1.1; checked by editing the live ConfigMap -> backend ok hits=2)
kubectl -n shop-frontend exec deploy/frontend -c nginx -- wget -qO- http://backend.shop-backend.svc.cluster.local:8080/   # -> backend ok hits=1
kubectl apply -f <rogue-client.yaml with the same runAs* fix>       # deploy/rogue 2/2
kubectl -n shop-frontend exec deploy/rogue -c curl -- curl -s -w ' [HTTP %{http_code}]' http://backend.shop-backend:8080/   # -> RBAC: access denied [HTTP 403]
kubectl apply -f observability/kuma-policies/meshmetric.yaml
# from a non-mesh pod: curl http://<backend-pod-ip>:5670/metrics
# -> 844 lines; inbound cluster envoy_cluster_name="localhost_8080"; envoy_cluster_upstream_rq_xx{...,envoy_response_code_class="2"};
#    histogram buckets exposed as le="500" (that Prometheus 3 stores it as le="500.0" is from its migration guide, not observed here)
```

Bugs this run caught (fixed afterwards): pod-level `runAsNonRoot` vs the injected root `kuma-init`, nginx HTTP/1.0 proxying returning 426, and Mesh/policy ordering (Mesh rejected before CA secrets, policies rejected before the Mesh).

Re-run on the fixed files (same kind cluster, after deleting the demo namespaces, policies, Mesh, CA secrets and ca-sync CronJob):

```bash
kubectl apply -f mesh/kuma/config/ca-sync.yaml     # plain kubectl ignores the Argo hook annotations, so the Job runs at once
kubectl -n kuma-system wait --for=condition=complete job/kuma-ca-sync-bootstrap   # -> condition met; both system.kuma.io/secret secrets created
kubectl apply -f mesh/kuma/config/mesh.yaml && kubectl apply -f mesh/kuma/config/policies.yaml   # -> Mesh + 5 policies created
kubectl apply -k mesh/demo-app && kubectl apply -f mesh/broken-cases/missing-permission/rogue-client.yaml   # -> all 6 pods 2/2 Running
kubectl -n shop-frontend exec deploy/frontend -c nginx -- wget -qO- http://127.0.0.1:8080/api/   # -> backend ok hits=1
kubectl -n shop-frontend exec deploy/rogue -c curl -- curl -s -w ' [HTTP %{http_code}]' http://backend.shop-backend:8080/   # -> RBAC: access denied [HTTP 403]
kind delete cluster --name kuma-validate
```

Requests in the first seconds after rollout returned 502 or a connection reset until the sidecars got their config; the first retry about 5 s later succeeded.
Not covered on kind: the Argo hook and wave behaviour, and the PodMonitor relabeling (no prometheus-operator).

### B. Deploy. **NOT YET EXECUTED** (illustrative; verify before use)

```bash
# NOT YET EXECUTED
cp terraform/envs/poc/terraform.tfvars.example terraform/envs/poc/terraform.tfvars   # edit project_id, authorized networks
terraform -chdir=terraform/envs/poc init
terraform -chdir=terraform/envs/poc plan -out tfplan
terraform -chdir=terraform/envs/poc apply tfplan     # run from a host that can reach the control plane (see tfvars example)

# NOT YET EXECUTED: bootstrap GitOps (needs the repo pushed to https://github.com/miqui/gke-kuma-platform-poc.git)
gcloud container clusters get-credentials gke-kuma-poc --region us-central1 --project <project>
# Grafana admin Secret BEFORE the root ApplicationSet: without it Grafana never starts, obs-kube-prometheus-stack
# never turns Healthy, and the health-gated observability waves 11-14 never sync. Generate the password; never paste one.
kubectl create namespace observability
kubectl -n observability create secret generic grafana-admin \
  --from-literal=admin-user=admin --from-literal=admin-password="$(openssl rand -base64 24)"
kubectl apply -f gitops/root-applicationset.yaml
```

### C. Post-deploy checks. **NOT YET EXECUTED**

```bash
# NOT YET EXECUTED
kubectl -n argocd get applications          # expect mesh, observability, cert-manager, kuma, demo-app, ...
kubectl get mesh default -o yaml            # mTLS mode STRICT
kubectl -n kuma-system get pods
kubectl -n shop-backend get pods            # 2/2 containers = sidecar injected
```

Debugging and the deliberately broken cases are in `docs/runbooks/debugging-mtls.md` and `mesh/broken-cases/` (also never run).
