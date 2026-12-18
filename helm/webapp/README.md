# Helm chart: un0ya2hw

A kétrétegű webalkalmazás (Nginx frontend + Python backend + load generator) teljes telepítése.

## Erőforrások

| Template | Erőforrás |
|---|---|
| `python-deployment.yaml` | Deployment `python-backend` |
| `python-service.yaml` | Service `python-backend` (ClusterIP) |
| `python-hpa.yaml` | HorizontalPodAutoscaler `python-hpa` |
| `nginx-configmap.yaml` | ConfigMap `nginx-config` (a `files/nginx.conf` és `files/index.html` alapján) |
| `nginx-deployment.yaml` | Deployment `nginx-frontend` |
| `nginx-service.yaml` | Service `nginx-frontend` (NodePort) |
| `load-generator-configmap.yaml` | ConfigMap `load-generator-config` |
| `load-generator-deployment.yaml` | Deployment `python-load-generator` |

## Telepítés

```bash
./deploy.sh                                     # a repó gyökeréből (install vagy upgrade)
# vagy közvetlenül:
helm upgrade --install webapp ./helm/webapp --namespace un0ya2 --create-namespace
```

## Paraméterek (`values.yaml`)

| Paraméter | Leírás | Alapérték |
|---|---|---|
| `python.image.repository` | Python image | `varbarna/python-homework` |
| `python.image.tag` | Python image tag | `"1.0"` |
| `python.replicas` | Kezdő replikaszám | `2` |
| `python.service.port` | Backend Service port (RandomPort-1) | `8427` |
| `python.resources.requests.cpu` / `.limits.cpu` | CPU request / limit | `100m` / `500m` |
| `python.resources.requests.memory` / `.limits.memory` | Memória request / limit | `128Mi` / `256Mi` |
| `python.probes.timeoutSeconds` | Probe timeout | `5` |
| `hpa.enabled` | HPA létrehozása | `true` |
| `hpa.minReplicas` / `hpa.maxReplicas` | Min. / max. replika | `2` / `5` |
| `hpa.targetCPUUtilizationPercentage` | CPU-célérték | `50` |
| `nginx.image.repository` / `.tag` | Nginx image | `nginx` / `"1.27"` |
| `nginx.replicas` | Nginx replikák | `1` |
| `nginx.pageVersion` | A HTML oldalon megjelenő verzió | `"1"` |
| `nginx.service.nodePort` | NodePort (RandomPort-2) | `31427` |
| `nginx.resources.*` | Nginx CPU / memória | `50m`/`250m`, `64Mi`/`128Mi` |
| `loadGenerator.replicas` | Load generator replikák | `1` |
| `loadGenerator.resources.*` | Load generator CPU / memória | `50m`/`200m`, `64Mi`/`128Mi` |
| `loadGenerator.config.requestInterval` | Szünet a kérés-csomagok között (mp) | `1` |
| `loadGenerator.config.computeDuration` | Számítás hossza (mp) | `5` |
| `loadGenerator.config.concurrentRequests` | Párhuzamos kérések | `3` |

Bármelyik érték parancssorból is felülírható, pl. `./deploy.sh --set loadGenerator.config.requestInterval=10`.

A `nginx-config` és a `load-generator-config` ConfigMap tartalmának változásakor a hozzájuk tartozó Deploymentek automatikusan újraindulnak (`checksum/config` annotáció).
