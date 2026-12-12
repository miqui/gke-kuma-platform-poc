# observability/

OSS observability stack (replaces Datadog) for the Kuma demo (`shop-frontend`, `shop-backend`). **Nothing was applied to a cluster.**

| Dir | Chart / source (pinned) | Notes |
|---|---|---|
| kube-prometheus-stack | chart 96.2.1 | Prometheus, Alertmanager, Grafana; `manifests/` = dashboards, PodMonitor, SLO burn rules |
| loki | chart 7.7.0 | single-binary, filesystem PVC (POC) |
| tempo | chart 1.24.4 | single-binary, local PVC (POC) |
| otel-collector | chart 0.184.3 | OTLP in (Kuma traces + access logs) -> Tempo / Loki |
| pyrra | git v0.10.2 CRD + local manifests | no verified Helm chart; SLOs in `slos/` |
| kuma-policies | local | MeshMetric / MeshTrace / MeshAccessLog (docs cited in-file) |
| _gen | - | generator for dashboards + burn rules |

Sync waves: kps 10 -> loki/tempo 11 -> otel 12 -> pyrra 13 -> kuma-policies 14 (all >= 10 so they sync after the mesh parent, wave 0).

## Autopilot notes
- Disabled: node-exporter (hostNetwork/hostPID/hostPath), kube-proxy/etcd/scheduler/controller-manager/apiserver scrapes (Google-managed).
  Managed alternatives: GKE system metrics + control-plane metrics in Cloud Monitoring / Managed Service for Prometheus; kubelet+cAdvisor kept.
- OTel collector host presets off; all workloads have resource requests; no privileged/host settings.
- Grafana admin Secret `grafana-admin` and Alertmanager receivers must be created out-of-band.
- Kuma policies assume mesh `default`, namespace `kuma-system`, Kuma 2.9.x docs.

## Validation actually run (local only)
- `kubeconform -ignore-missing-schemas`: 25 resources, 0 invalid (15 skipped: CRDs without schema).
- `promtool check rules` (built via `go install`): 44 rules OK.
- `helm template` of loki, tempo, otel-collector, kube-prometheus-stack with these values rendered without errors.
- Not validated: Argo sync, Pyrra behaviour, real metric label names, Kuma policy admission.
