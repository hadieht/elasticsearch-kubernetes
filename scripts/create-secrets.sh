#!/usr/bin/env bash
# Generates the TLS bundle and the elastic password, and stores them as
# Kubernetes Secrets. Requires: kubectl, docker. Secrets are never written
# into the repo.
set -euo pipefail
NS="${NS:-elasticsearch}"
VERSION="${ES_VERSION:-9.6.0}"
IMAGE="docker.elastic.co/elasticsearch/elasticsearch:${VERSION}"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
chmod 777 "$WORK"

kubectl get ns "$NS" >/dev/null 2>&1 || kubectl create ns "$NS"

docker run --rm -v "$WORK:/out" --entrypoint bash "$IMAGE" -c '
  set -e
  bin/elasticsearch-certutil ca --silent --pass "" --out /tmp/ca.p12
  bin/elasticsearch-certutil cert --silent --pass "" --ca /tmp/ca.p12 --ca-pass "" \
    --name elasticsearch \
    --dns "elasticsearch,elasticsearch.'"$NS"',elasticsearch.'"$NS"'.svc,elasticsearch.'"$NS"'.svc.cluster.local,*.elasticsearch-master-headless.'"$NS"'.svc,*.elasticsearch-data-headless.'"$NS"'.svc,localhost" \
    --out /out/elastic-certificates.p12
  openssl pkcs12 -in /tmp/ca.p12 -nokeys -passin pass: -out /out/ca.crt 2>/dev/null || true
'

PASSWORD="$(openssl rand -base64 24 | tr -d '/+=' | cut -c1-24)"
kubectl -n "$NS" create secret generic elasticsearch-certificates \
  --from-file=elastic-certificates.p12="$WORK/elastic-certificates.p12" \
  --from-file=ca.crt="$WORK/ca.crt" --dry-run=client -o yaml | kubectl apply -f -
kubectl -n "$NS" create secret generic elasticsearch-credentials \
  --from-literal=username=elastic --from-literal=password="$PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f -
echo "Secrets created. Read the password with:"
echo "  kubectl -n $NS get secret elasticsearch-credentials -o jsonpath='{.data.password}' | base64 -d"
