# Runbook: debugging Kuma mTLS (GKE Autopilot POC)

> **Honesty note:** nothing in `mesh/` has been applied to a cluster. Commands and "expected" outputs
> below are written from Kuma docs/knowledge, not observed. Verify on a scratch cluster first.
> Kuma OSS is the upstream of Kong Mesh; no Kong Mesh–only features are used.

Mesh `default`, backend `cert-manager-ca` (type `provided`, mode STRICT, dp cert expiry 1h).
Service tags: `frontend_shop-frontend_svc_8080`, `backend_shop-backend_svc_8080`, `redis_shop-backend_svc_6379`.
Docs: https://kuma.io/docs/2.14.x/policies/mutual-tls/ · https://kuma.io/docs/2.14.x/policies/meshtrafficpermission/ · https://kuma.io/docs/2.14.x/production/dp-config/cni/

## 0. Triage order
1. Is the pod in the mesh? (sidecar present, DP online)
2. Is the CA valid and the secrets present? (control plane side)
3. Is the leaf cert valid? (data plane side)
4. Is there an Allow? (authorization, not TLS)

## 1. Pod / sidecar / CNI
```bash
kubectl get ns shop-frontend shop-backend --show-labels | grep sidecar-injection
kubectl -n shop-backend get pods -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.spec.containers[*].name}{"\n"}{end}'   # expect app + kuma-sidecar
kubectl -n kube-system get ds | grep -i kuma-cni
kubectl -n kube-system logs ds/kuma-cni --tail=50
kubectl -n kuma-system logs deploy/kuma-control-plane --tail=100 | grep -iE 'inject|webhook|error'
```
Autopilot: pod stuck/rejected with NET_ADMIN or hostPath errors => cluster missing `--workload-policies=allow-net-admin`, or the CNI DaemonSet is not admitted (see caveat in `mesh/kuma/application.yaml`; CNI is off by default (`cni.enabled=false`, kuma-init + NET_ADMIN); `true` is the alternative).

## 2. Control plane + CA
```bash
kumactl config control-planes add --name poc --address http://localhost:5681   # after: kubectl -n kuma-system port-forward svc/kuma-control-plane 5681
kumactl get meshes -o yaml | grep -A15 mtls
kumactl get dataplanes --mesh default
kumactl inspect dataplanes --mesh default          # online/offline + cert expiration/regeneration counts
kubectl -n cert-manager get clusterissuer,certificate -A
kubectl -n kuma-system describe certificate kuma-mesh-ca
kubectl -n kuma-system get secret kuma-mesh-ca-tls kuma-mesh-ca-cert kuma-mesh-ca-key
kubectl -n kuma-system get cronjob,job | grep ca-sync
# CA validity (the Kuma secret holds PEM in key `value`)
kubectl -n kuma-system get secret kuma-mesh-ca-cert -o jsonpath='{.data.value}' | base64 -d | openssl x509 -noout -subject -issuer -dates
```
`Mesh` Ready/validation errors: `kubectl get mesh default -o yaml`, CP logs for `provided` CA errors (missing/invalid secret).

## 3. Leaf cert on the data plane
```bash
# Envoy admin listens on localhost inside the pod, so use exec rather than port-forward:
kumactl inspect dataplane <name>.shop-backend --type=config-dump | grep -A3 -i 'identity\|cert' | head
kubectl -n shop-backend exec deploy/backend -c kuma-sidecar -- wget -qO- localhost:9901/certs      # if wget exists in the image
kubectl -n shop-backend exec deploy/backend -c kuma-sidecar -- wget -qO- localhost:9901/stats | grep -E 'ssl\.(handshake|fail|connection_error)|ssl.*no_certificate'
kubectl -n shop-backend logs deploy/backend -c kuma-sidecar --tail=100 | grep -iE 'cert|tls|ssl|sds|secret'
```
Leaf validity should be ≈1h (`dpCert.rotation.expiration`). If `days_until_expiration`/`expiration_time` in `/certs` is in the past, rotation is failing: check CP reachability (xDS/SDS) from the DP and CP logs.

## 4. Authorization
```bash
kubectl -n kuma-system get meshtrafficpermission
kumactl inspect dataplane <frontend-pod>.shop-frontend --type=policies
kubectl -n shop-backend exec deploy/backend -c kuma-sidecar -- wget -qO- localhost:9901/stats | grep rbac   # rbac.denied counters
kubectl -n shop-backend logs deploy/backend -c kuma-sidecar | grep -i rbac
# end-to-end
kubectl -n shop-frontend exec deploy/frontend -c nginx -- wget -qO- localhost:8080/api/
```
HTTP 403 `RBAC: access denied` => cert is fine, an Allow is missing. TLS errors (`CERTIFICATE_VERIFY_FAILED`, handshake failures, `connection reset`) => sections 2–3.

## Broken cases (`mesh/broken-cases/`) — scratch cluster only
Auto-sync must exclude this directory.

### A. Expired cert — `expired-cert/make-expired-ca.sh`
1. Suspend CronJob `kuma-ca-sync` (command in script header). 2. Run script (replaces CA secrets with a CA whose notAfter is 2020-01-02).
**Expected:** within DP cert rotation (≤1h, sooner on DP restart: `kubectl -n shop-backend rollout restart deploy/backend`) new leaf certs fail validation/issuance; frontend→backend fails with TLS errors; CP logs complain about the CA. Diagnose with §2 `openssl x509 -dates` (shows 2020 dates) and §3.
**Fix:** unsuspend CronJob, `kubectl -n kuma-system create job --from=cronjob/kuma-ca-sync restore`, restart DPs.
Real-world variant: cert-manager failed to renew `kuma-mesh-ca` (`kubectl describe certificate`, `cmctl status certificate`), and `kuma-ca-sync` is failing so Kuma keeps the old CA.

### B. Missing permission — `missing-permission/rogue-client.yaml`
`rogue` is a valid mesh member (gets a good cert) but its tag `rogue_shop-frontend_svc_8080` has no Allow under `mesh-default-deny`.
```bash
kubectl apply -f mesh/broken-cases/missing-permission/rogue-client.yaml
kubectl -n shop-frontend exec deploy/rogue -c curl -- curl -si backend.shop-backend:8080
```
**Expected:** `403 RBAC: access denied` (HTTP) while `frontend` succeeds. Confirm via §4 `rbac.denied`. **Fix:** add a MeshTrafficPermission naming that tag (only if intended).

### C. SNI / identity mismatch — `identity-mismatch/backend-alias.yaml`
Kuma identity/SNI is derived from the `kuma.io/service` tag, not the DNS name you typed.
- `backend-alias` Service (9090→8080) yields tag `backend-alias_shop-backend_svc_9090`, which the Allow (`backend_..._8080`) doesn't cover. Expected: deny. Check with `kumactl inspect dataplane ... --type=policies` and `/clusters`/`/config_dump` for the cluster name.
- `plaintext-probe` (no sidecar) to a pod IP: expected failure under STRICT (connection reset / TLS required). Edit `POD_IP` first.
- Manual SNI check from an injected pod (needs an openssl-capable image; none included): `openssl s_client -connect <podIP>:8080 -servername wrong` — expected to fail verification since client has no mesh cert (the mesh requires client certs).
**Fix:** use the canonical Service/port, or add an explicit Allow for the alias tag.

## Known unknowns
- CNI DaemonSet on Autopilot (hostPath, root) is not documented by Kuma; may be rejected.
- Envoy admin access via `wget` inside `kuma-sidecar` depends on image tooling.
- `kuma-ca-sync` CronJob (alpine/k8s) is bespoke glue: cert-manager can't emit `system.kuma.io/secret`.
- Placeholder `repoURL` in `*-config` Applications.
