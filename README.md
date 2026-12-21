# Elasticsearch on Kubernetes

Production-style, highly available Elasticsearch **9.6.0** cluster for Kubernetes, packaged as plain manifests with [Kustomize](https://kustomize.io/) (built into `kubectl`).

## What you get

| Component | Kind | Replicas | Roles | Storage |
|---|---|---|---|---|
| `elasticsearch-master` | StatefulSet | 3 | `master` | 5Gi PVC each |
| `elasticsearch-data` | StatefulSet | 3 | `data`, `ingest` | 30Gi PVC each |
| `elasticsearch-coordinating` | Deployment | 2 | none (coordinating only) | ephemeral |

Best practices applied:

- Dedicated master / data / coordinating tiers; 3 masters for quorum
- Security on by default: authentication, TLS on transport **and** HTTP, password from a Secret
- `volumeClaimTemplates` (per-pod `ReadWriteOnce` storage) instead of a shared hostPath PV
- Headless Services for discovery, a single `elasticsearch` Service for clients
- PodDisruptionBudgets, topology spread across nodes, `RollingUpdate`
- Restricted Pod Security: non-root, seccomp `RuntimeDefault`, all capabilities dropped, no privileged init container, no service account token
- NetworkPolicy limiting transport traffic to cluster pods
- Memory requests equal limits; JVM heap set to about half of the memory limit
- Official image `docker.elastic.co/elasticsearch/elasticsearch`, version pinned in one place (`base/kustomization.yaml`)

## Requirements

- Kubernetes 1.28+ with a default StorageClass (manifests validated against 1.34 schemas)
- `kubectl` 1.28+ and `docker` (for the certificate script)
- Nodes with `vm.max_map_count=262144` (see below)
- Resources: roughly 3x2Gi + 3x4Gi + 2x2Gi memory with defaults. Reduce replicas, heap and memory for small test clusters (keep 3 masters for production).

## Deploy

```bash
# 1. Create the namespace, TLS certificates and the elastic password
./scripts/create-secrets.sh

# 2. Deploy
kubectl apply -k base

# 3. Watch it come up
kubectl -n elasticsearch get pods -w
```

The `elastic` password is stored in the `elasticsearch-credentials` Secret:

```bash
kubectl -n elasticsearch get secret elasticsearch-credentials -o jsonpath='{.data.password}' | base64 -d
```

### vm.max_map_count

Elasticsearch needs `vm.max_map_count >= 262144` on every node that runs it. Best practice is to set it on the node (`sysctl -w vm.max_map_count=262144`, persisted in `/etc/sysctl.d/`).

If you cannot, use the optional component, which adds a **privileged** init container (the namespace must then allow the `privileged` Pod Security level):

```bash
kubectl apply -k examples/with-sysctl-init
```

## Verify

```bash
kubectl -n elasticsearch get statefulset,deployment,pods,pvc,svc

kubectl -n elasticsearch port-forward svc/elasticsearch 9200:9200 &
PASS=$(kubectl -n elasticsearch get secret elasticsearch-credentials -o jsonpath='{.data.password}' | base64 -d)
curl -sk -u "elastic:$PASS" "https://localhost:9200/_cluster/health?pretty"
```

Expect `"status": "green"` and `"number_of_nodes": 8`.
`-k` skips verification of the self-signed CA; to verify, extract `ca.crt` from the `elasticsearch-certificates` Secret and use `--cacert`.

## Configuration

| What | Where |
|---|---|
| Image version | `images[].newTag` in `base/kustomization.yaml` |
| Replicas, heap, CPU/memory, disk size | `base/*.statefulset.yaml`, `base/coordinating.deployment.yaml` |
| StorageClass | uncomment `storageClassName` in the `volumeClaimTemplates` |
| External access | change the `elasticsearch` Service type, or add an Ingress/Gateway |
| Client access from other namespaces | extend `base/networkpolicy.yaml` |

If you change the master replica count, update `cluster.initial_master_nodes` as well. It is only used for the first bootstrap.

## Upgrading

Bump the image tag, check the [Elastic upgrade guide](https://www.elastic.co/docs/deploy-manage/upgrade) (upgrade one minor/major path at a time, snapshot first), then `kubectl apply -k base`. StatefulSets roll one pod at a time, guarded by the PodDisruptionBudgets.

## Notes and limitations

- TLS certificates are generated locally by `scripts/create-secrets.sh` and are valid for the default 3 years; rotate before expiry. Nothing secret is stored in this repo (`.gitignore` blocks `*.p12`, `*.crt`, `*.key`).
- Readiness uses TCP probes because the HTTP API requires authentication. For deeper health checks, use monitoring against `_cluster/health`.
- For managed operations (rolling upgrades, certificate rotation, Kibana, snapshots) consider [Elastic Cloud on Kubernetes (ECK)](https://www.elastic.co/docs/deploy-manage/deploy/cloud-on-k8s). This repo is the manual, transparent alternative.
- Back up with snapshot repositories (S3/GCS/Azure/NFS); PVCs are not a backup.
- Docker 18.9 / Kubernetes 1.16 from the original README are no longer supported; this version targets current Kubernetes with containerd.

## Migrating from the previous version

The old layout (hostPath PV, a data ReplicaSet, a single master, unsecured ES 7.9.3) is removed. A direct in-place upgrade from 7.9 to 9.x is not supported by Elasticsearch: snapshot the old cluster and restore it, or reindex from remote, into this one.

## License

See [LICENSE](LICENSE).
