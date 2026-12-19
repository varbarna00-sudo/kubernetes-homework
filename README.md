# Kubernetes homework – kétrétegű webalkalmazás
**Varga Barnabás (UN0YA2)**

## 1. Application overview

- **Nginx frontend:** kiszolgál egy HTML oldalt, az `/api/*` és `/health` kéréseket pedig továbbítja a Python backendnek.
- **Python backend (Flask):** `/api/message`, `/api/info`, `/api/compute?seconds=N` (legfeljebb 15 mp, prímszám-számítás), `/health`.
- **Load generator:** ugyanaz a Python image `APP_MODE=load-generator` módban; a backend Service-en keresztül kéréseket küld az `/api/compute` végpontra.

Minden erőforrás az `un0ya2` namespace-ben fut. RandomPort-1 = `8427`, RandomPort-2 = `31427`.

A feladatleírás a namespace-nél önellentmondó (néhol `webapp`, máshol a Neptun-kód szerepel). Mindenhol a Neptun-kódot (`un0ya2`) használtam; a `deploy.sh`-ban ez a `NAMESPACE` változó alapértéke (felülírható: `NAMESPACE=webapp ./deploy.sh`).

A tárgy klaszterén a worker node-ok CPU-foglaltsága 99% volt, ezért a Podok `Pending` állapotban maradtak (`Insufficient cpu`). A feladatleírás engedi saját klaszter használatát, így a megoldást a Docker Desktop Kubernetes klaszterén (egy node, metrics-serverrel) futtattam. A frontend itt a `http://localhost:31427` címen érhető el.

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
docker build -t varbarna/python-homework:2.0 ./python-app
docker push varbarna/python-homework:2.0
```
Az image a `python:3.12-slim` alapra épül, és az 5000-es portot teszi ki. Az üzemmódot az `APP_MODE` környezeti változó választja ki (`server` / `load-generator`). Az image a Docker Hubon érhető el: `varbarna/python-homework` (`1.0` és `2.0` tag).

A repóban a **2.0-s** forráskód van (az `/api/message` üzenete `Hello from Python! (version 2.0)`, az `APP_VERSION` alapértéke `2.0`). Az **1.0**-s image az eredeti forrásból épült, ami a `7c36951` commit szülőjében van (`git show 7c36951^:python-app/app.py`). A Helm chart alapértelmezetten az `1.0`-s tag-et használja (`python.image.tag`), ami a Docker Hubon elérhető.

## 4. Kubernetes deployment

```bash
kubectl create namespace un0ya2
kubectl apply -f k8s/python-service.yaml -f k8s/python-deployment.yaml
kubectl apply -f k8s/nginx-configmap.yaml -f k8s/nginx-service.yaml -f k8s/nginx-deployment.yaml
kubectl apply -f k8s/python-hpa.yaml
kubectl apply -f k8s/load-generator-configmap.yaml -f k8s/load-generator-deployment.yaml
kubectl get all -n un0ya2
```
Az Nginx konfigurációja és a HTML oldal az `nginx-config` ConfigMapből jön, kötetként csatolva. A `python-backend` Service-t az Nginx előtt kell létrehozni, mert az Nginx induláskor feloldja a nevét.

Az első telepítés után mindhárom Pod fut (`docs/06-get-all.txt`; a mérés a HPA és a load generator telepítése előtt készült):
```
NAME                              READY   STATUS    RESTARTS
nginx-frontend-5c9b7ff4bb-5qtcw   1/1     Running   0
python-backend-7fdbb7fd46-gnp9c   1/1     Running   0
python-backend-7fdbb7fd46-svksw   1/1     Running   0
```

![Frontend](docs/06-frontend.png)

## 5. Load generation

Paraméterek (`load-generator-config` ConfigMap, `envFrom`-mal betöltve):

| Paraméter | Leírás | Kezdőérték |
|---|---|---|
| `BACKEND_URL` | A Python backend Service URL-je | `http://python-backend:8427` |
| `REQUEST_INTERVAL` | Szünet két kérés-csomag között (mp) | `1` |
| `COMPUTE_DURATION` | Egy számítás hossza (mp) | `5` |
| `CONCURRENT_REQUESTS` | Párhuzamos kérések száma csomagonként | `3` |

Kísérletek (`k8s/experiments/`). Minden módosítás után: `kubectl rollout restart deployment/python-load-generator -n un0ya2`

| Kísérlet | Szünet | Számítás | Párhuzamos kérés | CPU-kihasználtság | Replikák |
|---|---|---|---|---|---|
| Low | 20 | 1 | 1 | 18% / 50% | 2 |
| Medium | 6 | 2 | 1 | 69% / 50% | 3 |
| High | 1 | 10 | 10 | 360–466% / 50% | 5 |

A load generator naplójából látszik, hogy magas terhelésnél a kérések több backend Podra oszlottak el (`docs/07-B-loadgen-logs.txt`).

## 6. Resource management

| Komponens | CPU request | CPU limit | Memória request | Memória limit |
|---|---|---|---|---|
| Python backend | 100m | 500m | 128Mi | 256Mi |
| Nginx frontend | 50m | 250m | 64Mi | 128Mi |
| Load generator | 50m | 200m | 64Mi | 128Mi |

Terhelés nélkül a Podok CPU-használata 1m körül volt (az Nginx és az egyik backend Pod 1m, a másik backend Pod a méréskor 102m, `docs/06-top-pods-idle.txt`). Magas terhelésnél (`docs/07-B-top-pods-high.txt`):
```
NAME                                     CPU(cores)   MEMORY(bytes)
nginx-frontend-5c9b7ff4bb-5qtcw          1m           13Mi
python-backend-7fdbb7fd46-488kb          157m         28Mi
python-backend-7fdbb7fd46-dgtnt          468m         28Mi
python-backend-7fdbb7fd46-gnp9c          457m         45Mi
python-backend-7fdbb7fd46-svksw          460m         39Mi
python-backend-7fdbb7fd46-xnwcg          160m         28Mi
python-load-generator-856dd45848-w7l5h   3m           28Mi
```

1. **CPU request és limit különbsége:** a request a garantált mennyiség, ez alapján helyezi el az ütemező a Podot. A limit az a maximum, amennyit a konténer használhat.
2. **Ha a konténer túllépné a CPU-limitet:** visszafogják (throttling), vagyis lelassul, de nem áll le. A mérésben a backend Podok kb. 465m-nél tetőztek, az 500m-es limit alatt.
3. **Ha a konténer túllépi a memórialimitet:** leállítják (`OOMKilled`), majd újraindul.
4. **A CPU request szerepe a HPA-nál:** a HPA a kihasználtságot a használat és a request hányadosaként számolja, így request nélkül nem tud skálázni.
5. **Legtöbb CPU magas terhelésnél:** a Python backend Podok (az öt közül három kb. 460m, kettő kb. 160m), mert ezek végzik a számítást. A load generator csak 3m-et, az Nginx 1m-et használt.

## 7. HPA

`k8s/python-hpa.yaml`: cél a `python-backend`, min. 2, max. 5 replika, 50%-os CPU-célérték, `autoscaling/v2`.

A kihasználtságot a CPU requesthez (100m) viszonyítva méri, tehát az 50% Podonként átlagosan 50m használatot jelent. A kívánt replikaszám = felfelé kerekítve (jelenlegi replikák × jelenlegi kihasználtság / 50%). Egy futó számítás akár 500m-et is használhat, ezért már kis terhelés is felskálázást okoz. Leskálázás előtt a HPA alapértelmezésben 5 percet vár.

- **Experiment A:** alacsony terhelésnél a kihasználtság 18%/50% volt, a replikaszám 2 maradt (`docs/07-A-low.txt`).
- **Experiment B:** magas terhelésnél 360%/50% → 5 replika. Ennél többet a HPA nem indított (`ScalingLimited: TooManyReplicas`, `docs/07-B-high.txt`, `docs/07-B-describe-hpa.txt`).
- **Experiment C:** a terhelés csökkentése után kb. 5 perccel visszaállt 2 replikára (`docs/07-C-scaledown.txt`).

A HPA eseményei (`docs/07-C-describe-hpa.txt`):
```
Normal  SuccessfulRescale  New size: 3; reason: cpu resource utilization (percentage of request) above target
Normal  SuccessfulRescale  New size: 5; reason: cpu resource utilization (percentage of request) above target
Normal  SuccessfulRescale  New size: 2; reason: All metrics below target
```

![HPA skálázás](docs/07-get-hpa.png)

## 8. Fault tolerance

- **Python Pod törlése:** a törölt Pod helyett azonnal létrejött egy új (`python-backend-7fdbb7fd46-t7v9v`), a HPA replikaszáma 2 maradt, és az alkalmazás az Nginxen keresztül végig elérhető volt (`docs/08-python-*.txt`).
- **Nginx Pod törlése:** új Pod jött létre (`nginx-frontend-5c9b7ff4bb-gqnx6`), és a frontend újra `HTTP 200`-at adott (`docs/08-nginx-*.txt`).

Válaszok:
- **Deployment:** leírja a kívánt állapotot (image, replikaszám), és ReplicaSeteken keresztül kezeli a frissítéseket (rolling update).
- **ReplicaSet:** gondoskodik róla, hogy mindig a megadott számú Pod fusson.
- **Service:** állandó nevet és IP-címet ad a Podoknak, és elosztja köztük a kéréseket.
- **Miért nem romlik el az alkalmazás egy Pod törlésétől:** a ReplicaSet azonnal új Podot indít helyette, a Service pedig addig a többi Podra küldi a forgalmat.
- **A HPA replikaszáma Pod törlésekor:** nem változik, a ReplicaSet csak pótolja a hiányzó Podot.

### Frissítések

- **Nginx ConfigMap:** a módosított HTML oldalt (`k8s/experiments/nginx-configmap-v2.yaml`) alkalmaztam, majd újraindítottam a Deploymentet. Az Nginx image-et nem kellett újraépíteni (`docs/09-1-*.txt`).
- **Python image 1.0 → 2.0:** az `/api/message` üzenetét módosítottam, majd `kubectl set image` paranccsal frissítettem. A rolling update alatt a másodpercenként küldött kérésekre végig sikeres válasz érkezett, a `version` fokozatosan váltott `1.0`-ról `2.0`-ra. A régi ReplicaSet 0, az új 2 Podra állt (`docs/09-2-*.txt`).
- **Load-generator ConfigMap:** a közepes terhelés beállításait alkalmaztam és újraindítottam a load generatort. A napló az új értékekkel indult (`interval=6.0 duration=2.0 concurrency=1`), a HPA 4 replikára skálázott (`docs/09-3-*.txt`).

![Frontend v2](docs/09-1-frontend-v2.png)

## 9. Helm

```bash
helm lint ./helm/webapp
helm template webapp ./helm/webapp --namespace un0ya2
./deploy.sh
helm list -n un0ya2
helm status webapp -n un0ya2
helm get values webapp -n un0ya2
helm uninstall webapp -n un0ya2
```
A chart neve `un0ya2hw`, minden beállítás a `helm/webapp/values.yaml` fájlban van. A namespace-t a `--create-namespace` kapcsoló hozza létre. A `deploy.sh` ellenőrzi, hogy telepítve van-e a Helm, a release létezésétől függően `install`-t vagy `upgrade`-et futtat, végül kiírja a release állapotát.

- **Install:** `STATUS: deployed`, `REVISION: 1` (`docs/10-C-install.txt`). A `deploy.sh` Helm 4 esetén automatikusan hozzáadja a `--server-side=false` kapcsolót (lásd lent).
- **Upgrade:** a `values.yaml`-ban a `requestInterval` értékét 1-ről 10-re módosítottam, majd újra lefuttattam a `./deploy.sh`-t. A release `REVISION: 2`, `STATUS: deployed` lett (`docs/10-E-history.txt`), a ConfigMapben `REQUEST_INTERVAL: "10"` szerepelt, és a load generator az új értékkel (`interval=10.0`) indult újra (`docs/10-E-configmap.txt`).
- **Helm 4 és `--server-side=false`:** a Helm 4 új telepítésnél alapból server-side apply-t használ. Ilyenkor a Helm birtokolja a Deployment `spec.replicas` mezőjét, amit a HPA skálázás közben átállít, így az upgrade `conflict ... .spec.replicas` hibával elbukott. Ezért a `deploy.sh` Helm 4 alatt `--server-side=false` kapcsolóval fut (Helm 3 alatt nincs rá szükség). A chartban a `replicas: 2` megmaradt, mert a feladat szerint a backend 2 replikával indul.
- **Replikaszám az upgrade alatt:** az upgrade a backendet rövid időre visszaállította a chartban megadott 2 replikára (`docs/10-E-replicas-before.txt`: 5/5, `docs/10-E-replicas.txt`: 2/2), mert a Helm a Deployment `replicas: 2` értékét is alkalmazza. A HPA a terhelés miatt ezután újra felskálázta (`docs/10-E-hpa-after.txt`).
- **Uninstall:** törli a release összes erőforrását (3 Deployment, 2 Service, 2 ConfigMap, HPA). A namespace megmarad (`un0ya2 Active`), mert nem része a chartnak (`docs/10-F-uninstall.txt`).
- **Újratelepítés:** ugyanazzal a `./deploy.sh` paranccsal sikeres volt (`docs/10-F-reinstall.txt`).

## 10. Test results

| # | Teszt | Eredmény | Bizonyíték |
|---|---|---|---|
| 1 | Frontend elérése | Az Nginx visszaadja a HTML oldalt | `docs/06-frontend-html.txt`, `docs/06-frontend.png` |
| 2 | /api/message hívása | `"Hello from Python!"` | `docs/06-api-message.txt` |
| 3 | /api/info ismételt hívása | Két különböző hostname (`...-svksw`, `...-gnp9c`) | `docs/06-api-info-hostnames.txt` |
| 4 | /api/compute hívása | 3,0 mp számítás | `docs/06-api-compute.txt` |
| 5 | Backend replikák ellenőrzése | 2 Python Pod fut | `docs/06-get-all.txt` |
| 6 | Erőforrás-fogyasztás ellenőrzése | A `kubectl top` működik | `docs/06-top-pods-idle.txt`, `docs/06-top-nodes.txt` |
| 7 | Load generator terhelésének növelése | A backend CPU-ja kb. 460m-re nőtt | `docs/07-B-top-pods-high.txt` |
| 8 | HPA megfigyelése | 2 → 3 → 5 replika, 5 fölé nem ment | `docs/07-B-high.txt`, `docs/07-get-hpa.png` |
| 9 | Terhelés csökkentése | Vissza 2 replikára | `docs/07-C-scaledown.txt` |
| 10 | Python Pod törlése | Új Pod jött létre | `docs/08-python-*.txt` |
| 11 | Nginx Pod törlése | Új Pod jött létre | `docs/08-nginx-*.txt` |
| 12 | ConfigMap módosítása | Az új HTML oldal és az új load-generator beállítások érvényesültek | `docs/09-1-*.txt`, `docs/09-1-frontend-v2.png`, `docs/09-3-*.txt` |
| 13 | Python image frissítése | Rolling update 1.0 → 2.0, kiesés nélkül | `docs/09-2-*.txt` |
| 14 | Telepítés Helm-mel | Minden erőforrás települt | `docs/10-C-install.txt` |
| 15 | Frissítés Helm-mel | REVISION 2 `deployed`, az új érték érvényesült | `docs/10-E-*.txt` |
| 16 | Eltávolítás Helm-mel | A release törlődött, a namespace megmaradt | `docs/10-F-uninstall.txt` |

