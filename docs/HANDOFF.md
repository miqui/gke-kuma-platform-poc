# HANDOFF

Facts here come from repo files (README, CI, manifests). Items marked **UNVERIFIED** were never observed on a real cluster.

## 1. Project state

**Built and statically checked only. Nothing has been applied to GKE** (no `terraform plan/apply`, no Argo sync, no `kubectl`).

Stack: private **GKE Autopilot**; **Kuma OSS** (Kong Mesh upstream, chart 3.0.1); **cert-manager** (v1.21.3) self-signed CA; **Argo CD** app-of-apps (ApplicationSet); kube-prometheus-stack, Loki, Tempo, OTel Collector, **Pyrra** (SLOs).

Repo map:
- `terraform/modules/gke-platform`: VPC, subnet, Cloud Router/NAT, deny-all ingress firewall, private Autopilot cluster
- `terraform/envs/poc`: env root; module plus Argo CD `helm_release` (lock file committed; `.tfvars` gitignored, see `terraform.tfvars.example`)
- `gitops/root-applicationset.yaml`: parents `mesh` (wave 0) and `observability` (wave 10); glob `*/application.yaml`, excludes `broken-cases/**`
- `mesh/`: cert-manager (0), kuma (1, incl. `config/ca-sync.yaml`), demo-app (2), `broken-cases/` (manual only)
- `observability/`: kube-prometheus-stack 10, loki 11, tempo 11, otel-collector 12, pyrra 13, kuma-policies 14; `_gen/gen.py`
- `policy/gke.rego` + `policy/testdata/`: conftest rules and pass/fail fixtures
- `docs/`: architecture (.drawio/.png), `slo/slo-spec.md`, `runbooks/debugging-mtls.md`
- `.github/workflows/ci.yml`

## 2. Decision log
- **Autopilot** chosen by Miguel. Standard was proposed first; Autopilot has Kuma CNI caveats (accepted).
- **cert-manager self-signed CA** over Vault (simplicity; CA sync is custom glue, see risks).
- **Pyrra** over Sloth for SLOs.
- **Datadog -> OSS** stack (Prometheus/Grafana, Loki, Tempo+OTel, Pyrra).
- **Fallback:** `cni.enabled=false` in `mesh/kuma/application.yaml` (uses `kuma-init` with NET_ADMIN) if the CNI DaemonSet is rejected.

## 3. Known risks / unverified
- **Kuma CNI on Autopilot:** needs the `allow_net_admin` workload policy (set in Terraform `main.tf`, passes validate, never applied). CNI needs hostPath + root container; Autopilot may reject.
- **`kuma-ca-sync` CronJob** (`mesh/kuma/config/ca-sync.yaml`): custom, untested; image never pulled.
- **Private endpoint** (`enable_private_endpoint` default true): Helm/Argo bootstrap needs bastion/IAP; `master_authorized_networks` default is empty, must set.
- **ApplicationSet `*/application.yaml` glob** with `directory.include`/`recurse`: untested.
- **Pyrra:** image `ghcr.io/pyrra-dev/pyrra:v0.10.2` assumed to exist (per manifest comment); `alerting.disabled` unverified.
- **Envoy/Kuma metric label names** in SLO rules/dashboards are assumed.
- **Deny-all ingress firewall** (priority 65534) untested alongside GKE auto-created rules.
- **conftest fixtures** are hand-written, not from a real `terraform show -json`.
- **Tool versions differ from CI:** kubeconform local 0.8.0 vs CI 0.6.7; checkov 3.4.14 vs `3.2.*`; terraform 1.16.2 vs 1.12.2. tflint not in Homebrew (CI uses setup-tflint).
- No Alertmanager receivers / Grafana admin Secret in repo; node-exporter and control-plane scrapes disabled (Autopilot).
- README's "no commits or remote yet" is stale (branch is pushed, PR #1 open); ApplicationSet `repoURL` is `https://github.com/miqui/gke-kuma-platform-poc.git`, `targetRevision: main`, so Argo sees nothing until merged.

## 4. Validation plan (**ALL NOT YET EXECUTED**; run only with GCP creds)
1. Config: `cp terraform/envs/poc/terraform.tfvars.example terraform/envs/poc/terraform.tfvars` (set project_id, authorized networks).
2. NOT YET EXECUTED: `terraform -chdir=terraform/envs/poc init && terraform -chdir=terraform/envs/poc plan -out tfplan`; optionally `terraform show -json tfplan > plan.json && conftest test plan.json -p policy` (replaces hand-written fixtures).
3. NOT YET EXECUTED: `terraform -chdir=terraform/envs/poc apply tfplan` from a host that reaches the private endpoint (bastion/IAP; the Helm provider needs it too).
4. NOT YET EXECUTED: `gcloud container clusters get-credentials gke-kuma-poc --region us-central1 --project <project>` (via IAP tunnel); then `kubectl apply -f gitops/root-applicationset.yaml` (requires PR merged to `main`).
5. NOT YET EXECUTED: watch sync order: `kubectl -n argocd get applications -w` (cert-manager 0, kuma 1, demo-app 2, observability 10-14). Confirm the glob generated the expected children.
6. NOT YET EXECUTED: verify **CNI first** (`kubectl -n kuma-system get pods`; if rejected, apply fallback) and **CA sync** (`kubectl -n kuma-system get cronjob,job,secret`; Kuma control plane logs).
7. NOT YET EXECUTED: strict mTLS: `kubectl get mesh default -o yaml`; `kubectl -n shop-backend get pods` (2/2). Then the 3 broken cases in `mesh/broken-cases/` (expired-cert, missing-permission, identity-mismatch) per `docs/runbooks/debugging-mtls.md`.
8. NOT YET EXECUTED: observability: Prometheus targets, Grafana dashboards, Loki/Tempo data, real metric labels vs `observability/kube-prometheus-stack/manifests/shop-slo-burn-rate.rules.yaml`, Pyrra SLO objects, trigger a burn-rate alert.
9. NOT YET EXECUTED: teardown: `terraform -chdir=terraform/envs/poc destroy` (check `deletion_protection`).
10. Then update README "Run manually" B/C with **real outputs only**.

## 5. Conventions
- All git via `/Users/miqui/development/scripts/git-workflow.sh` only (`init`/`change`/`update`).
- Before any push: `betterleaks dir .` (bare `betterleaks .` errors).
- `gh` blocker: `unset GITHUB_TOKEN GH_TOKEN` then `gh auth switch -u miqui`.
- `main` protected; PR required; required checks: `lint`, `security`, `secrets`.
- Miguel merges PRs himself; never `gh pr merge`.
- Coding is done by subagents.
- Never paste secrets; use vault/1Password.
- Tear down the cluster after every session.
- Honest docs: document only commands actually executed.

## 6. CI (`.github/workflows/ci.yml`; on pull_request and push to main; ubuntu-24.04)
- **lint**: terraform 1.12.2 (fmt, validate both dirs), tflint (setup-tflint@v4, `--recursive`), helm lint (local charts), kubeconform v0.6.7 (`-strict`, datreeio CRDs catalog; paths gitops mesh observability)
- **security**: checkov `3.2.*` (python 3.12), conftest v0.56.0 (pass fixture must pass, fail fixture must be rejected)
- **secrets**: betterleaks v1.10.1 `dir .` (fetch-depth 0)
