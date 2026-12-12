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
| Kong Mesh | **Kuma** (OSS upstream, chart 3.0.1) | mTLS STRICT, MeshTrafficPermission default-deny. Kong Mesh-only features (enterprise RBAC, OPA, FIPS, support) are not replicated. |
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

- **Kuma CNI / NET_ADMIN (unverified).** Kuma's docs require a cluster created with the `allow-net-admin` workload policy on Autopilot.
  The module sets `allow_net_admin = true` (passes `terraform validate`, but never applied). The Kuma CNI DaemonSet needs hostPath mounts and a root
  container, which Autopilot may reject. **Fallback:** set `cni.enabled=false` in `mesh/kuma/application.yaml` so the `kuma-init` container with
  NET_ADMIN is used instead.
- **Private endpoint.** `enable_private_endpoint` defaults to `true`: the control plane has no public address. Terraform's Helm provider (Argo CD install),
  `kubectl` and `argocd` must run from inside the VPC or via a bastion / IAP tunnel, and the caller's range must be in `master_authorized_networks`
  (the default is empty, so set it).
- Observability disables node-exporter and control-plane scrapes (not possible on Autopilot); see `observability/README.md`.
- Grafana admin Secret and Alertmanager receivers are not in the repo and must be created out-of-band (no paging/Slack routing is configured).
- Mesh CA: cert-manager output is re-published for Kuma's `provided` CA by a CronJob (`mesh/kuma/config/ca-sync.yaml`), which is POC glue, not an official integration; its image was never pulled.

## Production checklist

- [ ] Apply and verify on a real cluster (Autopilot CNI/NET_ADMIN, Kuma admission of all policies, Argo include glob).
- [ ] Remote Terraform state (GCS backend with locking); no local state.
- [ ] Loki/Tempo on object storage (GCS via Workload Identity) and distributed/simple-scalable modes; the POC uses single-binary + PVC.
- [ ] Workload Identity bindings (the pool is enabled, no GSAs are bound).
- [ ] Alertmanager receivers, on-call routing, Grafana auth/SSO via external secrets.
- [ ] Binary Authorization, RBAC Google Groups, VPC flow logs (checkov skips in `modules/gke-platform/main.tf` list the reasons).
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
helm template kuma kuma/kuma --version 3.0.1 -n kuma-system | grep -c '^kind:'                      # 27
helm template cert-manager jetstack/cert-manager --version v1.21.3 -n cert-manager \
  --set crds.enabled=true | grep -c '^kind:'                                                         # 50

conftest test policy/testdata/plan-pass.json -p policy
# -> 5 tests, 5 passed, 0 warnings, 0 failures, 0 exceptions
conftest test policy/testdata/plan-fail.json -p policy     # expected to FAIL (exit 1)
# -> 6 tests, 0 passed, 6 failures (private nodes, private endpoint, 0.0.0.0/0, workload identity, 2 missing labels)

betterleaks dir .        # `betterleaks .` errors; the `dir` subcommand is required
# -> INF scanned ~139284 bytes (139.28 KB) ... INF no leaks found   (betterleaks 1.7.3 and 1.10.1)
```

`terraform plan` was **not** run (needs GCP credentials). The conftest fixtures are hand-written JSON in the shape of `terraform show -json`;
they test the policy, not a real plan.

### B. Deploy. **NOT YET EXECUTED** (illustrative; verify before use)

```bash
# NOT YET EXECUTED
cp terraform/envs/poc/terraform.tfvars.example terraform/envs/poc/terraform.tfvars   # edit project_id, authorized networks
terraform -chdir=terraform/envs/poc init
terraform -chdir=terraform/envs/poc plan -out tfplan
terraform -chdir=terraform/envs/poc apply tfplan     # run from a host that can reach the private endpoint (bastion/IAP)

# NOT YET EXECUTED: bootstrap GitOps (needs the repo pushed to https://github.com/miqui/gke-kuma-platform-poc.git)
gcloud container clusters get-credentials gke-kuma-poc --region us-central1 --project <project>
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
