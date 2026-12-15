# Deliberately broken cases (for docs/runbooks/debugging-mtls.md)

DO NOT auto-sync this directory. Apply by hand to a scratch cluster. None of this has been run;
"Expected symptom" lines are derived from Kuma behavior as documented, not observed.

| Dir | Breaks | Expected symptom |
|---|---|---|
| `expired-cert/` | Mesh CA secrets replaced with an already-expired CA | DPs can't get valid leaf certs; mTLS handshakes fail |
| `missing-permission/` | Client with a service identity that has no Allow under default-deny | RBAC denied (HTTP 403 / connection reset on TCP) |
| `identity-mismatch/` | Service alias whose kuma.io/service tag differs from the one the allow policy names; plus plaintext-to-pod-IP | no matching allow -> denied; plaintext rejected under STRICT |
