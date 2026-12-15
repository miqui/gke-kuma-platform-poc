#!/usr/bin/env bash
# Breaks mTLS by replacing the Mesh CA secrets with an already-expired CA. SCRATCH CLUSTER ONLY.
# Suspend the sync CronJob first or it will overwrite the secrets within 15 minutes:
#   kubectl -n kuma-system patch cronjob kuma-ca-sync -p '{"spec":{"suspend":true}}'
# Restore: unsuspend + `kubectl -n kuma-system create job --from=cronjob/kuma-ca-sync restore`
# Existing DP leaf certs (1h) keep working until they expire; new/rotated ones fail.
set -euo pipefail
d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
openssl ecparam -name prime256v1 -genkey -noout -out "$d/ca.key"
openssl req -new -key "$d/ca.key" -subj "/CN=expired-poc-ca" -out "$d/ca.csr"
mkdir -p "$d/db"; : > "$d/db/index"; echo 01 > "$d/db/serial"
cat > "$d/ca.cnf" <<EOF
[ca]
default_ca=c
[c]
database=$d/db/index
new_certs_dir=$d/db
serial=$d/db/serial
default_md=sha256
policy=p
[p]
commonName=supplied
[ext]
basicConstraints=critical,CA:true
keyUsage=critical,keyCertSign,cRLSign,digitalSignature
EOF
openssl ca -batch -selfsign -config "$d/ca.cnf" -extensions ext -keyfile "$d/ca.key" \
  -in "$d/ca.csr" -out "$d/ca.crt" -notext -startdate 20200101000000Z -enddate 20200102000000Z
openssl x509 -in "$d/ca.crt" -noout -enddate
for p in "ca.crt:kuma-mesh-ca-cert" "ca.key:kuma-mesh-ca-key"; do
  kubectl -n kuma-system create secret generic "${p##*:}" --type=system.kuma.io/secret \
    --from-file=value="$d/${p%%:*}" --dry-run=client -o yaml \
    | kubectl label --local -f - kuma.io/mesh=default -o yaml | kubectl apply -f -
done
