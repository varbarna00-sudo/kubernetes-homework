# Kubernetes homework – kétrétegű webalkalmazás
**Varga Barnabás, UN0YA2**

## 1. Application overview

- **Nginx frontend:** kiszolgál egy HTML oldalt, az `/api/*` és `/health` kéréseket továbbítja a Python backendnek.
- **Python backend:** Flask alkalmazás a `/api/message`, `/api/info`, `/api/compute?seconds=N` és `/health` végpontokkal. A `/api/compute` prímszámokat számol, legfeljebb 15 másodpercig.
- **Load generator:** ugyanaz a Python image `APP_MODE=load-generator` módban. A backend Service-en keresztül kéréseket küld az `/api/compute` végpontra.

Mindenhol az `un0ya2` namespace-t használtam. RandomPort-1 = `8427`, RandomPort-2 = `31427`.

A megoldás a Docker Desktop Kubernetes klaszterén fut, a frontend a `http://localhost:31427` címen érhető el.

## 2. Architecture

```
Böngésző / HTTP kliens
        │  http://<NODE-IP>:31427
        ▼
nginx-frontend: Deployment 1 replika, NodePort Service, ConfigMap nginx-config
        │  http://python-backend:8427
        ▼
python-backend: Deployment 2–5 replika, ClusterIP Service, HPA python-hpa
        ▲  http://python-backend:8427
        │
python-load-generator: Deployment 1 replika, ConfigMap load-generator-config
```

## 3. Docker image creation

```bash
docker build -t varbarna/python-homework:2.0 ./python-app
docker push varbarna/python-homework:2.0
```

Az image a `python:3.12-slim` alapra épül, és az 5000-es portot teszi ki. Az üzemmódot az `APP_MODE` környezeti változó választja ki: `server` vagy `load-generator`. Az image a Docker Hubon érhető el: `varbarna/python-homework`, `1.0` és `2.0` taggel.

A repóban a 2.0-s forráskód van. Az 1.0-s image a `7c36951` commit előtti forrásból készült. A Helm chart alapértelmezetten az `1.0` taget használja.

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

Az első telepítés után a Podok futnak. Kimenet: `docs/06-get-all.txt`
```
NAME                              READY   STATUS    RESTARTS
nginx-frontend-5c9b7ff4bb-5qtcw   1/1     Running   0
python-backend-7fdbb7fd46-gnp9c   1/1     Running   0
python-backend-7fdbb7fd46-svksw   1/1     Running   0
```

![Frontend](docs/06-frontend.png)

## 5. Load generation

A load generator a `load-generator-config` ConfigMapből, `envFrom`-mal olvassa a paramétereket:

| Paraméter | Leírás | Kezdőérték |
|---|---|---|
| `BACKEND_URL` | A Python backend Service URL-je | `http://python-backend:8427` |
| `REQUEST_INTERVAL` | Szünet két kérés-csomag között, másodpercben | `1` |
| `COMPUTE_DURATION` | Egy számítás hossza, másodpercben | `5` |
| `CONCURRENT_REQUESTS` | Párhuzamos kérések száma csomagonként | `3` |

Kísérletek: `k8s/experiments/`. Minden módosítás után: `kubectl rollout restart deployment/python-load-generator -n un0ya2`

| Kísérlet | Szünet | Számítás | Párhuzamos kérés | CPU-kihasználtság | Replikák |
|---|---|---|---|---|---|
| Low | 20 | 1 | 1 | 18% / 50% | 2 |
| Medium | 6 | 2 | 1 | 69% / 50% | 3 |
| High | 1 | 10 | 10 | 360–466% / 50% | 5 |

Magas terhelésnél a kérések több backend Podra oszlottak el. Kimenet: `docs/07-B-loadgen-logs.txt`

## 6. Resource management

| Komponens | CPU request | CPU limit | Memória request | Memória limit |
|---|---|---|---|---|
| Python backend | 100m | 500m | 128Mi | 256Mi |
| Nginx frontend | 50m | 250m | 64Mi | 128Mi |
| Load generator | 50m | 200m | 64Mi | 128Mi |

Terhelés nélkül az Nginx és az egyik backend Pod 1m-et, a másik backend Pod 102m-et használt. Kimenet: `docs/06-top-pods-idle.txt`

Magas terhelésnél a `kubectl top pods` kimenete a `docs/07-B-top-pods-high.txt` fájlban van:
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
2. **Ha a konténer túllépné a CPU-limitet:** visszafogják, vagyis lelassul, de nem áll le. A mérésben a backend Podok kb. 465m-nél tetőztek, az 500m-es limit alatt.
3. **Ha a konténer túllépi a memórialimitet:** `OOMKilled` állapottal leállítják, majd újraindul.
4. **A CPU request szerepe a HPA-nál:** a HPA a kihasználtságot a használat és a request hányadosaként számolja, így request nélkül nem tud skálázni.
5. **Legtöbb CPU magas terhelésnél:** a Python backend Podok, az öt közül három kb. 460m, kettő kb. 160m. Ezek végzik a számítást. A load generator 3m-et, az Nginx 1m-et használt.

## 7. HPA

`k8s/python-hpa.yaml`: cél a `python-backend`, min. 2, max. 5 replika, 50%-os CPU-célérték, `autoscaling/v2`.

A kihasználtságot a CPU requesthez, vagyis 100m-hez viszonyítva méri, tehát az 50% Podonként átlagosan 50m használatot jelent. A kívánt replikaszám a jelenlegi replikák és a kihasználtság szorzata osztva 50%-kal, felfelé kerekítve. Egy futó számítás akár 500m-et is használhat, ezért már kis terhelés is felskálázást okoz. Leskálázás előtt a HPA alapértelmezésben 5 percet vár.

- **Experiment A:** alacsony terhelésnél a kihasználtság 18%/50% volt, a replikaszám 2 maradt. Kimenet: `docs/07-A-low.txt`
- **Experiment B:** magas terhelésnél 360%/50% mellett 5 replikára skálázott, ennél többet nem indított. Kimenet: `docs/07-B-high.txt`, `docs/07-B-describe-hpa.txt`
- **Experiment C:** a terhelés csökkentése után kb. 5 perccel visszaállt 2 replikára. Kimenet: `docs/07-C-scaledown.txt`

A HPA eseményei a `docs/07-C-describe-hpa.txt` fájlban vannak:
```
Normal  SuccessfulRescale  New size: 3; reason: cpu resource utilization (percentage of request) above target
Normal  SuccessfulRescale  New size: 5; reason: cpu resource utilization (percentage of request) above target
Normal  SuccessfulRescale  New size: 2; reason: All metrics below target
```

![HPA skálázás](docs/07-get-hpa.png)

## 8. Fault tolerance

- **Python Pod törlése:** a törölt Pod helyett azonnal új jött létre: `python-backend-7fdbb7fd46-t7v9v`. A HPA replikaszáma 2 maradt, az alkalmazás az Nginxen keresztül végig elérhető volt. Kimenet: `docs/08-python-*.txt`
- **Nginx Pod törlése:** új Pod jött létre: `nginx-frontend-5c9b7ff4bb-gqnx6`. A frontend újra `HTTP 200`-at adott. Kimenet: `docs/08-nginx-*.txt`

Válaszok:
- **Deployment:** leírja a kívánt állapotot, például az image-et és a replikaszámot, és ReplicaSeteken keresztül kezeli a frissítéseket.
- **ReplicaSet:** gondoskodik róla, hogy mindig a megadott számú Pod fusson.
- **Service:** állandó nevet és IP-címet ad a Podoknak, és elosztja köztük a kéréseket.
- **Miért nem romlik el az alkalmazás egy Pod törlésétől:** a ReplicaSet azonnal új Podot indít helyette, a Service pedig addig a többi Podra küldi a forgalmat.
- **A HPA replikaszáma Pod törlésekor:** nem változik, a ReplicaSet csak pótolja a hiányzó Podot.

### Frissítések

- **Nginx ConfigMap:** a módosított HTML oldalt alkalmaztam, majd újraindítottam a Deploymentet. Az Nginx image-et nem kellett újraépíteni. Fájlok: `k8s/experiments/nginx-configmap-v2.yaml`, `docs/09-1-*.txt`
- **Python image 1.0 → 2.0:** az `/api/message` üzenetét módosítottam, majd `kubectl set image` paranccsal frissítettem. A rolling update alatt a másodpercenként küldött kérésekre végig sikeres válasz érkezett, a `version` fokozatosan váltott `1.0`-ról `2.0`-ra. A régi ReplicaSet 0, az új 2 Podra állt. Kimenet: `docs/09-2-*.txt`
- **Load-generator ConfigMap:** a közepes terhelés beállításait alkalmaztam és újraindítottam a load generatort. A napló az új értékekkel indult: `interval=6.0 duration=2.0 concurrency=1`. A HPA 4 replikára skálázott. Kimenet: `docs/09-3-*.txt`

![Frontend v2](docs/09-1-frontend-v2.png)

## 9. Helm

```bash
helm lint ./helm/webapp
helm template webapp ./helm/webapp --namespace un0ya2
./deploy.sh
helm list -n un0ya2
helm status webapp -n un0ya2
helm get values webapp -n un0ya2 --all
helm uninstall webapp -n un0ya2
```

A chart neve `un0ya2hw`, minden beállítás a `helm/webapp/values.yaml` fájlban van. A namespace-t a `--create-namespace` kapcsoló hozza létre. A `deploy.sh` ellenőrzi, hogy telepítve van-e a Helm, a release létezésétől függően `install`-t vagy `upgrade`-et futtat, végül kiírja a release állapotát. Helm 4 alatt `--server-side=false` kapcsolóval fut, mert a Helm 4 alapból server-side apply-t használ, ami ütközik a HPA által módosított `replicas` mezővel.

- **Install:** `STATUS: deployed`, `REVISION: 1`. Kimenet: `docs/10-C-install.txt`
- **Upgrade:** a `values.yaml`-ban a `requestInterval` értékét 1-ről 10-re módosítottam, majd újra lefuttattam a `./deploy.sh`-t. A release `REVISION: 2`, `STATUS: deployed` lett, a ConfigMapben `REQUEST_INTERVAL: "10"` szerepel, és a load generator `interval=10.0` értékkel indult újra. Kimenet: `docs/10-E-history.txt`, `docs/10-E-configmap.txt`
- **Replikaszám az upgrade alatt:** az upgrade a backendet rövid időre visszaállította a chartban megadott 2 replikára, `5/5` helyett `2/2`, a HPA ezután újra felskálázta. Kimenet: `docs/10-E-replicas-before.txt`, `docs/10-E-replicas.txt`, `docs/10-E-hpa-after.txt`
- **Uninstall:** törli a release összes erőforrását: 3 Deployment, 2 Service, 2 ConfigMap, HPA. A namespace megmarad, mert nem része a chartnak. Kimenet: `docs/10-F-uninstall.txt`
- **Újratelepítés:** ugyanazzal a `./deploy.sh` paranccsal sikeres volt. Kimenet: `docs/10-F-reinstall.txt`

## 10. Test results

| # | Teszt | Eredmény | Bizonyíték |
|---|---|---|---|
| 1 | Frontend elérése | Az Nginx visszaadja a HTML oldalt | `docs/06-frontend-html.txt`, `docs/06-frontend.png` |
| 2 | /api/message hívása | `"Hello from Python!"` | `docs/06-api-message.txt` |
| 3 | /api/info ismételt hívása | Két különböző hostname: `...-svksw`, `...-gnp9c` | `docs/06-api-info-hostnames.txt` |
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
