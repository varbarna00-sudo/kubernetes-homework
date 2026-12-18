# Kubernetes homework – kétrétegű webalkalmazás (UN0YA2)

## 1. Application overview

- **Nginx frontend:** kiszolgál egy HTML oldalt, az `/api/*` és `/health` kéréseket pedig továbbítja a Python backendnek.
- **Python backend (Flask):** `/api/message`, `/api/info`, `/api/compute?seconds=N` (legfeljebb 15 mp, prímszám-számítás), `/health`.
- **Load generator:** ugyanaz a Python image `APP_MODE=load-generator` módban; a backend Service-en keresztül kéréseket küld az `/api/compute` végpontra.

Minden erőforrás az `un0ya2` namespace-ben fut. RandomPort-1 = `8427`, RandomPort-2 = `31427`.

## 2. Architecture

```
Böngésző / HTTP kliens
        │  http://<NODE-IP>:31427
        ▼
nginx-frontend  (Deployment 1 replika, NodePort Service, ConfigMap nginx-config)
        │  http://python-backend:8427  (Service DNS név)
        ▼
python-backend  (Deployment 2–5 replika, ClusterIP Service, HPA python-hpa)
        ▲  http://python-backend:8427  (Service DNS név)
        │
python-load-generator  (Deployment 1 replika, ConfigMap load-generator-config)
```

## 3. Docker image creation

```bash
docker build -t varbarna/python-homework:1.0 ./python-app
docker push varbarna/python-homework:1.0
```
Az image a `python:3.12-slim` alapra épül, és az 5000-es portot teszi ki. Az üzemmódot az `APP_MODE` környezeti változó választja ki (`server` / `load-generator`).

## 4. Kubernetes deployment

```bash
kubectl apply -f k8s/python-service.yaml -f k8s/python-deployment.yaml
kubectl apply -f k8s/nginx-configmap.yaml -f k8s/nginx-service.yaml -f k8s/nginx-deployment.yaml
kubectl apply -f k8s/python-hpa.yaml
kubectl apply -f k8s/load-generator-configmap.yaml -f k8s/load-generator-deployment.yaml
kubectl get all -n un0ya2
```
Az Nginx konfigurációja és a HTML oldal az `nginx-config` ConfigMapből jön, kötetként csatolva.

<!-- TODO: kubectl get all kimenet -->

## 5. Load generation

Paraméterek (`load-generator-config` ConfigMap, `envFrom`-mal betöltve):

| Paraméter | Leírás | Kezdőérték |
|---|---|---|
| `BACKEND_URL` | A Python backend Service URL-je | `http://python-backend:8427` |
| `REQUEST_INTERVAL` | Szünet két kérés-csomag között (mp) | `1` |
| `COMPUTE_DURATION` | Egy számítás hossza (mp) | `5` |
| `CONCURRENT_REQUESTS` | Párhuzamos kérések száma csomagonként | `3` |

Kísérletek (`k8s/experiments/`). Minden módosítás után: `kubectl rollout restart deployment/python-load-generator -n un0ya2`

| Kísérlet | Szünet | Számítás | Párhuzamos kérés | Eredmény |
|---|---|---|---|---|
| Low | 20 | 1 | 1 | <!-- TODO --> |
| Medium | 6 | 2 | 1 | <!-- TODO --> |
| High | 1 | 10 | 10 | <!-- TODO --> |

## 6. Resource management

| Komponens | CPU request | CPU limit | Memória request | Memória limit |
|---|---|---|---|---|
| Python backend | 100m | 500m | 128Mi | 256Mi |
| Nginx frontend | 50m | 250m | 64Mi | 128Mi |
| Load generator | 50m | 200m | 64Mi | 128Mi |

<!-- TODO: kubectl top pods kimenet (terhelés nélkül és magas terhelésnél) -->

1. **CPU request és limit különbsége:** a request a garantált mennyiség, ez alapján helyezi el az ütemező a Podot. A limit az a maximum, amennyit a konténer használhat.
2. **Ha a konténer túllépné a CPU-limitet:** visszafogják (throttling), vagyis lelassul, de nem áll le.
3. **Ha a konténer túllépi a memórialimitet:** leállítják (`OOMKilled`), majd újraindul.
4. **A CPU request szerepe a HPA-nál:** a HPA a kihasználtságot a használat és a request hányadosaként számolja, így request nélkül nem tud skálázni.
5. **Legtöbb CPU magas terhelésnél:** a Python backend Podok, mert ezek végzik a számítást.

## 7. HPA

`k8s/python-hpa.yaml`: cél a `python-backend`, min. 2, max. 5 replika, 50%-os CPU-célérték, `autoscaling/v2`.

A kihasználtságot a CPU requesthez (100m) viszonyítva méri, tehát az 50% Podonként átlagosan 50m használatot jelent. A kívánt replikaszám = felfelé kerekítve (jelenlegi replikák × jelenlegi kihasználtság / 50%). Leskálázás előtt alapértelmezésben 5 percet vár.

<!-- TODO: Experiment A – 2 replika alacsony terhelésnél -->
<!-- TODO: Experiment B – felskálázás max. 5-ig -->
<!-- TODO: Experiment C – vissza 2 replikára -->

## 8. Fault tolerance

<!-- TODO: Python és Nginx Pod törlése, kimenetek -->

- **Deployment:** leírja a kívánt állapotot (image, replikaszám), és ReplicaSeteken keresztül kezeli a frissítéseket (rolling update).
- **ReplicaSet:** gondoskodik róla, hogy mindig a megadott számú Pod fusson.
- **Service:** állandó nevet és IP-címet ad a Podoknak, és elosztja köztük a kéréseket.
- **Miért nem romlik el az alkalmazás egy Pod törlésétől:** a ReplicaSet azonnal új Podot indít helyette, a Service pedig addig a többi Podra küldi a forgalmat.
- **A HPA replikaszáma Pod törlésekor:** nem változik, a ReplicaSet csak pótolja a hiányzó Podot.

## 9. Helm

```bash
helm lint ./helm/webapp
helm template webapp ./helm/webapp --namespace un0ya2
./deploy.sh                                   # telepítés vagy frissítés
helm list -n un0ya2
helm status webapp -n un0ya2
helm get values webapp -n un0ya2
helm uninstall webapp -n un0ya2
```
Minden beállítás a `helm/webapp/values.yaml` fájlban van. A namespace-t a `--create-namespace` kapcsoló hozza létre.

**Uninstall:** törli a release összes erőforrását (3 Deployment, 2 Service, 2 ConfigMap, HPA). A namespace megmarad, mert nem része a chartnak.

<!-- TODO: install, upgrade, uninstall kimenetek -->

## 10. Test results

| # | Teszt | Eredmény |
|---|---|---|
| 1 | Frontend elérése | <!-- TODO --> |
| 2 | /api/message hívása | |
| 3 | /api/info ismételt hívása | |
| 4 | /api/compute hívása | |
| 5 | Backend replikák ellenőrzése | |
| 6 | Erőforrás-fogyasztás ellenőrzése | |
| 7 | Load generator terhelésének növelése | |
| 8 | HPA megfigyelése | |
| 9 | Terhelés csökkentése | |
| 10 | Python Pod törlése | |
| 11 | Nginx Pod törlése | |
| 12 | ConfigMap módosítása | |
| 13 | Python image frissítése | |
| 14 | Telepítés Helm-mel | |
| 15 | Frissítés Helm-mel | |
| 16 | Eltávolítás Helm-mel | |

<!-- TODO: képernyőképek -->
