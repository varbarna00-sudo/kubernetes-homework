# Kubernetes homework – Two-tier web application (UN0YA2)

## 1. Application overview

- **Nginx frontend:** serves a HTML page and forwards `/api/*` and `/health` to the Python backend.
- **Python backend (Flask):** `/api/message`, `/api/info`, `/api/compute?seconds=N` (max. 15 s, prime calculation), `/health`.
- **Load generator:** the same Python image with `APP_MODE=load-generator`; sends requests to `/api/compute` through the backend Service.

All resources run in the `un0ya2` namespace. RandomPort-1 = `8427`, RandomPort-2 = `31427`.

## 2. Architecture

```
Browser / HTTP client
        │  http://<NODE-IP>:31427
        ▼
nginx-frontend  (Deployment 1 replica, NodePort Service, ConfigMap nginx-config)
        │  http://python-backend:8427  (Service DNS)
        ▼
python-backend  (Deployment 2–5 replicas, ClusterIP Service, HPA python-hpa)
        ▲  http://python-backend:8427  (Service DNS)
        │
python-load-generator  (Deployment 1 replica, ConfigMap load-generator-config)
```

## 3. Docker image creation

```bash
docker build -t varbarna/python-homework:1.0 ./python-app
docker push varbarna/python-homework:1.0
```
The image is based on `python:3.12-slim`, exposes port 5000. The mode is selected with `APP_MODE` (`server` / `load-generator`).

## 4. Kubernetes deployment

```bash
kubectl apply -f k8s/python-service.yaml -f k8s/python-deployment.yaml
kubectl apply -f k8s/nginx-configmap.yaml -f k8s/nginx-service.yaml -f k8s/nginx-deployment.yaml
kubectl apply -f k8s/python-hpa.yaml
kubectl apply -f k8s/load-generator-configmap.yaml -f k8s/load-generator-deployment.yaml
kubectl get all -n un0ya2
```
The Nginx configuration and HTML page come from the `nginx-config` ConfigMap (mounted as volumes).

<!-- TODO: kubectl get all kimenet -->

## 5. Load generation

Parameters (ConfigMap `load-generator-config`, loaded with `envFrom`):

| Parameter | Description | Initial value |
|---|---|---|
| `BACKEND_URL` | Python backend Service URL | `http://python-backend:8427` |
| `REQUEST_INTERVAL` | Delay between request batches (s) | `1` |
| `COMPUTE_DURATION` | Duration of each calculation (s) | `5` |
| `CONCURRENT_REQUESTS` | Simultaneous requests per batch | `3` |

Experiments (`k8s/experiments/`), after each change: `kubectl rollout restart deployment/python-load-generator -n un0ya2`

| Experiment | Interval | Duration | Concurrency | Result |
|---|---|---|---|---|
| Low | 20 | 1 | 1 | <!-- TODO --> |
| Medium | 6 | 2 | 1 | <!-- TODO --> |
| High | 1 | 10 | 10 | <!-- TODO --> |

## 6. Resource management

| Component | CPU request | CPU limit | Memory request | Memory limit |
|---|---|---|---|---|
| Python backend | 100m | 500m | 128Mi | 256Mi |
| Nginx frontend | 50m | 250m | 64Mi | 128Mi |
| Load generator | 50m | 200m | 64Mi | 128Mi |

<!-- TODO: kubectl top pods kimenet (terhelés nélkül és magas terhelésnél) -->

1. **CPU request vs. limit:** the request is the guaranteed amount, the scheduler uses it to place the Pod. The limit is the maximum the container can use.
2. **Exceeding the CPU limit:** the container is throttled (slowed down), not killed.
3. **Exceeding the memory limit:** the container is killed (`OOMKilled`) and restarted.
4. **CPU requests and HPA:** the HPA calculates utilization as usage / request, so without a request it cannot scale.
5. **Highest CPU in the high-load experiment:** the Python backend Pods, because they run the calculation.

## 7. HPA

`k8s/python-hpa.yaml`: target `python-backend`, min 2, max 5 replicas, CPU target 50%, `autoscaling/v2`.

Utilization is measured relative to the CPU request (100m), so 50% means 50m average usage per Pod. Desired replicas = ceil(current replicas × current utilization / 50%). Scale-down waits 5 minutes by default.

<!-- TODO: Experiment A – 2 replika alacsony terhelésnél -->
<!-- TODO: Experiment B – felskálázás max. 5-ig -->
<!-- TODO: Experiment C – vissza 2 replikára -->

## 8. Fault tolerance

<!-- TODO: Python és Nginx Pod törlése, kimenetek -->

- **Deployment:** describes the desired state (image, replicas) and manages rolling updates through ReplicaSets.
- **ReplicaSet:** keeps the given number of Pods running.
- **Service:** gives a stable name and IP for the Pods and load-balances between them.
- **Why deleting a Pod does not break the application:** the ReplicaSet immediately creates a replacement, and the Service sends traffic to the remaining Pods meanwhile.
- **HPA replica count after deleting a Pod:** it does not change; the ReplicaSet only replaces the missing Pod.

## 9. Helm

```bash
helm lint ./helm/webapp
helm template webapp ./helm/webapp --namespace un0ya2
./deploy.sh                                   # install or upgrade
helm list -n un0ya2
helm status webapp -n un0ya2
helm get values webapp -n un0ya2
helm uninstall webapp -n un0ya2
```
All configuration is in `helm/webapp/values.yaml`. The namespace is created with `--create-namespace`.

**Uninstall:** removes all resources of the release (3 Deployments, 2 Services, 2 ConfigMaps, HPA). The namespace remains, because it is not part of the chart.

<!-- TODO: install, upgrade, uninstall kimenetek -->

## 10. Test results

| # | Test | Result |
|---|---|---|
| 1 | Access the frontend | <!-- TODO --> |
| 2 | Call /api/message | |
| 3 | Call /api/info repeatedly | |
| 4 | Call /api/compute | |
| 5 | Inspect backend replicas | |
| 6 | Inspect resource consumption | |
| 7 | Increase load-generator workload | |
| 8 | Observe HPA | |
| 9 | Reduce generated load | |
| 10 | Delete a Python Pod | |
| 11 | Delete the Nginx Pod | |
| 12 | Change a ConfigMap | |
| 13 | Upgrade a Python image | |
| 14 | Deploy using Helm | |
| 15 | Upgrade using Helm | |
| 16 | Uninstall using Helm | |

<!-- TODO: képernyőképek -->
