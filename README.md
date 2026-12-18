# Kubernetes homework – Multi-component cloud native application

**Kétrétegű webalkalmazás Nginx frontenddel, Python (Flask) backenddel, Kubernetes HPA-val és Helm charttal**

| | |
|---|---|
| Hallgató | <!-- TODO: Név --> (Neptun: **UN0YA2**) |
| Namespace | `un0ya2` |
| Docker image | [`varbarna/python-homework`](https://hub.docker.com/r/varbarna/python-homework) (`1.0`, `2.0`) |
| Helm chart | `un0ya2hw` (`helm/webapp/`) |
| Klaszter | a tárgy Kubernetes klasztere (v1.30.14, 1 control-plane + 4 worker node), elérés SSH jump hoston keresztül |

> **AI-használat:** a megoldás elkészítéséhez AI-asszisztenst (Claude) használtam. A kódot és a konfigurációkat átnéztem, a klaszteren lefuttattam és teszteltem, a működésüket értem.

## Tartalom
1. [Az alkalmazás áttekintése](#1-az-alkalmazás-áttekintése)
2. [Architektúra](#2-architektúra)
3. [Docker image készítése](#3-docker-image-készítése)
4. [Telepítés Kubernetes manifestekkel](#4-telepítés-kubernetes-manifestekkel)
5. [Terhelésgenerálás (load generator)](#5-terhelésgenerálás-load-generator)
6. [Erőforrás-kezelés](#6-erőforrás-kezelés)
7. [HPA – automatikus skálázás](#7-hpa--automatikus-skálázás)
8. [Hibatűrés és helyreállás](#8-hibatűrés-és-helyreállás)
9. [Helm](#9-helm)
10. [Teszteredmények](#10-teszteredmények)

### A repository felépítése
```
kubernetes-homework/
├── python-app/            # Flask backend + load generator (közös image)
│   ├── app.py
│   ├── Dockerfile
│   └── requirements.txt
├── nginx/                 # az Nginx konfiguráció és a HTML oldal forrása
│   ├── index.html
│   └── nginx.conf
├── k8s/                   # nyers Kubernetes manifestek (Helm előtti telepítés)
│   ├── python-deployment.yaml, python-service.yaml, python-hpa.yaml
│   ├── nginx-configmap.yaml, nginx-deployment.yaml, nginx-service.yaml
│   ├── load-generator-configmap.yaml, load-generator-deployment.yaml
│   └── experiments/       # a kísérletekhez használt ConfigMap-változatok
├── helm/webapp/           # Helm chart (név: un0ya2hw)
│   ├── Chart.yaml, values.yaml, README.md
│   ├── files/             # nginx.conf és index.html sablonok
│   └── templates/         # mind a 8 erőforrás template-je
├── scripts/watch-hpa.sh   # HPA-kísérletek időbélyeges naplózása
├── docs/                  # terminálkimenetek és képernyőképek
├── deploy.sh              # telepítés / frissítés Helm-mel
└── README.md
```

---

## 1. Az alkalmazás áttekintése

Az alkalmazás három komponensből áll, mindegyik a `un0ya2` namespace-ben fut:

| Komponens | Feladat | Kubernetes erőforrások |
|---|---|---|
| **Nginx frontend** | Kiszolgál egy HTML oldalt, és reverse proxyként továbbítja az `/api/*` és `/health` kéréseket a Python backendnek | Deployment (1 replika), NodePort Service (`31427`), ConfigMap (`nginx-config`) |
| **Python backend** | Flask alkalmazás 4 végponttal, köztük egy CPU-igényes számítással | Deployment (2–5 replika), ClusterIP Service (`8427`), HPA |
| **Load generator** | Ugyanaz a Python image `APP_MODE=load-generator` módban: folyamatosan kéréseket küld a backend Service-nek | Deployment (1 replika), ConfigMap (`load-generator-config`) |

A Python backend végpontjai:

| Végpont | Leírás | Példa válasz |
|---|---|---|
| `/api/message` | Egyszerű JSON üzenet | `{"message": "Hello from Python!", "application": "Kubernetes homework"}` |
| `/api/info` | A kiszolgáló példány hostneve (= Pod neve) és verziója | `{"hostname": "python-backend-…", "version": "1.0"}` |
| `/api/compute?seconds=N` | N másodpercig prímszámokat keres (max. 15 mp) | `{"hostname": "…", "execution_time": 3.0, "calculation": "prime numbers", "result": 98163}` |
| `/health` | Mindig HTTP 200 – a readiness és liveness probe használja | `{"status": "ok"}` |

---

## 2. Architektúra

```mermaid
flowchart TB
    client["Böngésző / HTTP kliens"]
    subgraph ns["Namespace: un0ya2"]
        nsvc["Service: nginx-frontend<br/>NodePort 31427 → 80"]
        nginx["Deployment: nginx-frontend<br/>1 replika · nginx:1.27"]
        ncm[("ConfigMap: nginx-config<br/>nginx.conf + index.html")]
        psvc["Service: python-backend<br/>ClusterIP 8427 → 5000"]
        py["Deployment: python-backend<br/>2–5 replika · APP_MODE=server"]
        hpa{{"HPA: python-hpa<br/>CPU 50%, min 2, max 5"}}
        lg["Deployment: python-load-generator<br/>1 replika · APP_MODE=load-generator"]
        lcm[("ConfigMap: load-generator-config")]
    end
    client -->|"http://NODE-IP:31427"| nsvc --> nginx
    ncm -. kötetként csatolva .-> nginx
    nginx -->|"http://python-backend:8427 (Service DNS)"| psvc
    lg -->|"GET /api/compute (Service DNS)"| psvc
    lcm -. envFrom .-> lg
    psvc --> py
    hpa -. skálázza .-> py
```

A kommunikáció mindig a Service-ek DNS nevén keresztül történik (`python-backend:8427`), Pod IP-címeket sehol sem használunk. A load generator az Nginxtől függetlenül, közvetlenül a backend Service-t terheli.

---

## 3. Docker image készítése

A `python-app/Dockerfile` a hivatalos `python:3.12-slim` image-re épül, telepíti a függőségeket (`flask`, `requests`), bemásolja az `app.py`-t, és kiteszi az 5000-es portot. Ugyanaz az image szolgál ki **két üzemmódot**, ezt az `APP_MODE` környezeti változó választja ki:

| `APP_MODE` | Mit indít |
|---|---|
| `server` (alapértelmezett) | Flask HTTP szerver a 4 végponttal |
| `load-generator` | végtelen ciklus: N párhuzamos kérés az `/api/compute`-ra (`ThreadPoolExecutor`), majd várakozás |

Építés, helyi teszt és feltöltés:
```bash
docker build -t python-homework:1.0 ./python-app
docker run --rm -p 5000:5000 python-homework:1.0        # teszt: http://localhost:5000/api/message

docker tag python-homework:1.0 varbarna/python-homework:1.0
docker push varbarna/python-homework:1.0
```
Az image azért került a Docker Hubra, mert a klaszter node-jai nem a saját gépemen futnak, így a helyben épített image-et nem érnék el.

<!-- TODO (opcionális): docs/03-docker-local-test.png -->

---

## 4. Telepítés Kubernetes manifestekkel

A Helm előtt minden komponenst nyers YAML manifestekkel telepítettem (`k8s/` mappa). A sorrend számít: a `python-backend` Service-nek az Nginx előtt kell léteznie, mert az Nginx induláskor feloldja a nevét.

```bash
kubectl create namespace un0ya2            # ha még nem létezik
kubectl apply -f k8s/python-service.yaml -f k8s/python-deployment.yaml
kubectl apply -f k8s/nginx-configmap.yaml -f k8s/nginx-service.yaml -f k8s/nginx-deployment.yaml
kubectl apply -f k8s/python-hpa.yaml
kubectl apply -f k8s/load-generator-configmap.yaml -f k8s/load-generator-deployment.yaml
kubectl get all -n un0ya2
```

Fontosabb megoldások:
- **Nginx konfiguráció ConfigMapből:** a `nginx-config` ConfigMap két kulcsot tartalmaz (`nginx.conf`, `index.html`). A Deployment két kötetként csatolja: a konfigurációt `/etc/nginx/conf.d/default.conf`-ként, a HTML-t `/usr/share/nginx/html/index.html`-ként. Így a HTML vagy a konfiguráció módosításához nem kell új image.
- **Reverse proxy:** az `nginx.conf` a `/` útvonalon a HTML oldalt szolgálja ki, az `/api/` és `/health` útvonalakat a `http://python-backend:8427` címre továbbítja.
- **Probe-ok:** a backend readiness és liveness probe-ja a `/health` végpontot hívja. A timeout 5 mp, mert nagy CPU-terhelésnél (és a 500m-es limit miatti throttling mellett) a Flask lassabban válaszol, és az alapértelmezett 1 mp felesleges újraindításokat okozna.

**Megjegyzés a namespace-ről:** a feladatleírás néhol `webapp` namespace-t említ, a technikai megkötések 1. pontja viszont a Neptun-kódot írja elő. Az egységesség kedvéért minden erőforrás a `un0ya2` namespace-ben van; a `deploy.sh`-ban a `NAMESPACE` változóval ez átállítható.

**Portok:** RandomPort-1 = `8427` (a backend Service portja), RandomPort-2 = `31427` (az Nginx NodePortja). Telepítés előtt `kubectl get svc -A | grep 31427` paranccsal ellenőriztem, hogy más nem használja.

<!-- TODO: docs/06-get-all.txt kimenetének beillesztése -->
```
(ide jön: kubectl get all -n un0ya2 -o wide)
```

---

## 5. Terhelésgenerálás (load generator)

A load generator ugyanazt az image-et futtatja (`varbarna/python-homework`), csak `APP_MODE=load-generator` beállítással. Minden paraméterét a `load-generator-config` ConfigMapből kapja környezeti változóként (`envFrom`); a Python kódban nincs beégetett alapérték.

| Paraméter | Jelentés | Kezdőérték |
|---|---|---|
| `BACKEND_URL` | A backend Service URL-je | `http://python-backend:8427` |
| `REQUEST_INTERVAL` | Szünet két kérés-csomag között (mp) | `1` |
| `COMPUTE_DURATION` | Egy számítás hossza (mp) – a `seconds` paraméter | `5` |
| `CONCURRENT_REQUESTS` | Párhuzamos kérések száma csomagonként | `3` |

Működés: elküld `CONCURRENT_REQUESTS` darab párhuzamos kérést az `/api/compute?seconds=COMPUTE_DURATION` végpontra, megvárja mindet, naplózza az eredményt (státusz, hostname, futási idő) vagy a hibát, majd `REQUEST_INTERVAL` másodpercet vár, és kezdi elölről.

**Fontos:** a ConfigMapből betöltött környezeti változók a futó konténerben nem frissülnek, ezért a ConfigMap módosítása után újra kell indítani a Deploymentet:
```bash
kubectl apply -f k8s/experiments/load-high.yaml
kubectl rollout restart deployment/python-load-generator -n un0ya2
```

### A három terhelési szint

| Kísérlet | `REQUEST_INTERVAL` | `COMPUTE_DURATION` | `CONCURRENT_REQUESTS` | Becsült CPU-igény | Várt replikaszám | Mért eredmény |
|---|---|---|---|---|---|---|
| Low (`load-low.yaml`) | 20 | 1 | 1 | ≈ 500m · 1/21 ≈ 25m | 2 (min) | <!-- TODO --> |
| Medium (`load-medium.yaml`) | 6 | 2 | 1 | ≈ 500m · 2/8 ≈ 125m | ≈ 3 | <!-- TODO --> |
| High (`load-high.yaml`) | 1 | 10 | 10 | > 2000m | 5 (max) | <!-- TODO --> |

A becslés logikája: egy futó számítás egyetlen Python szálat terhel, ami legfeljebb a konténer CPU-limitjét (500m) tudja használni. Az átlagos CPU-igény így kb. `párhuzamos kérések × 500m × számítási idő / (számítási idő + szünet)`, a HPA pedig kb. `CPU-igény / 50m` replikát szeretne (lásd 7. fejezet).

<!-- TODO: docs/07-A-loadgen-logs.txt, docs/07-B-loadgen-logs.txt részletei (különböző hostnevekkel) -->

---

## 6. Erőforrás-kezelés

| Komponens | CPU request | CPU limit | Memória request | Memória limit |
|---|---|---|---|---|
| Python backend | 100m | 500m | 128Mi | 256Mi |
| Nginx frontend | 50m | 250m | 64Mi | 128Mi |
| Load generator | 50m | 200m | 64Mi | 128Mi |

Monitorozás: `kubectl top pods -n un0ya2` és `kubectl top nodes` (a klaszteren fut a metrics-server).

<!-- TODO: docs/06-top-pods-idle.txt és docs/07-B-top-pods-high.txt beillesztése -->

### Kérdések

**1. Mi a különbség a CPU request és a CPU limit között?**
A **request** az a CPU-mennyiség, amelyet a konténer számára garantálunk. Az ütemező (scheduler) ez alapján dönti el, melyik node-ra fér el a Pod (a node-on lévő Podok requestjeinek összege nem lépheti túl a node kapacitását), és szűkösség esetén ez alapján osztja el a CPU-időt a konténerek között. A **limit** a felső korlát: ennél több CPU-t a konténer akkor sem kaphat, ha a node-on lenne szabad kapacitás. A request tehát a tervezéshez és a garanciához kell, a limit a többi alkalmazás védelméhez.

**2. Mi történik, ha egy konténer több CPU-t próbál használni, mint a limitje?**
A CPU „összenyomható" erőforrás: a konténert ilyenkor nem állítják le, hanem **visszafogják (throttling)**. A Linux CFS ütemező minden 100 ms-os periódusban csak a limitnek megfelelő CPU-időt adja meg (500m esetén 50 ms-ot), utána a periódus végéig várakoztatja a folyamatot. Az alkalmazás tovább fut, csak lassabban. A kísérletben ez látszik is: egy backend Pod CPU-fogyasztása a terhelés alatt a 500m körül tetőzik.

**3. Mi történik, ha egy konténer túllépi a memórialimitjét?**
A memória nem összenyomható erőforrás, ezért ha a konténer a limitnél több memóriát próbál lefoglalni, a kernel **OOM killer**-e leállítja (a státusz `OOMKilled`). A kubelet a `restartPolicy` szerint újraindítja; ha a probléma ismétlődik, a Pod `CrashLoopBackOff` állapotba kerül.

**4. Miért fontos a CPU request a HPA szempontjából?**
A HPA a CPU-kihasználtságot **a requesthez viszonyítva** számolja: `kihasználtság = tényleges CPU-használat / CPU request`. Request nélkül nincs mihez viszonyítani, ilyenkor a HPA nem tud skálázni (a `TARGETS` oszlopban `<unknown>` látszik). A request nagysága azt is meghatározza, mennyire érzékeny a skálázás: 100m-es request és 50%-os cél mellett már Podonként átlagosan 50m CPU-használat elég a felskálázáshoz.

**5. Melyik komponens fogyasztja a legtöbb CPU-t a magas terhelésű kísérletben?**
A **Python backend Podok**, mert ezek végzik a prímszám-számítást. A load generator idejének nagy részében csak a válaszokra vár (I/O), ezért alig használ CPU-t, az Nginxen pedig a load generator kérései át sem mennek. <!-- TODO: igazolás a docs/07-B-top-pods-high.txt alapján -->

---

## 7. HPA – automatikus skálázás

A `k8s/python-hpa.yaml` (`autoscaling/v2`) a `python-backend` Deploymentet skálázza CPU-kihasználtság alapján:

| Paraméter | Érték |
|---|---|
| Név | `python-hpa` |
| Cél | Deployment `python-backend` |
| Min. / max. replika | 2 / 5 |
| CPU-célérték | 50% (a requesthez viszonyítva) |

### A CPU request, a kihasználtság és a skálázás kapcsolata
A HPA kb. 15 másodpercenként lekérdezi a metrics-servertől a Podok CPU-használatát, és ezzel a képlettel számolja a kívánt replikaszámot:

```
kívánt replikák = ceil( jelenlegi replikák × jelenlegi átlagos kihasználtság / célkihasználtság )
```

Példa: 2 replika, mindkettő átlagosan 250m CPU-t használ → kihasználtság = 250m / 100m = **250%** → `ceil(2 × 250 / 50) = 10`, de a maximum 5, tehát **5 replika** lesz. Mivel egy futó számítás akár 500m-et (a request 500%-át) is használhat, a HPA nagyon érzékeny: ezért kellett az alacsony terhelésű kísérlethez nagyon ritka, rövid kéréseket beállítani.

Leskálázásnál a HPA szándékosan óvatos: alapértelmezésben 5 percig figyeli a javaslatokat (*scale-down stabilization window*), és csak az ez alatti legnagyobb javasolt értékre skáláz le. Ez megakadályozza, hogy a replikaszám ide-oda ugráljon.

### Experiment A – minimális replikaszám (alacsony terhelés)
<!-- TODO: docs/07-A-low.txt részlete: REPLICAS = 2, TARGETS kb. 10-20%/50% -->

### Experiment B – felskálázás
<!-- TODO: docs/07-B-high.txt részlete: 2 → 4 → 5, és hogy nem megy 5 fölé -->
<!-- TODO: kép: docs/07-B-hpa-watch.png -->

### Experiment C – leskálázás
<!-- TODO: docs/07-C-scaledown.txt részlete: 5 → … → 2 kb. 5-7 perc alatt -->
<!-- TODO: docs/07-C-describe-hpa.txt Events része -->

---

## 8. Hibatűrés és helyreállás

### Python backend Pod törlése
<!-- TODO: docs/08-python-*.txt -->
Egy backend Pod törlése után a ReplicaSet azonnal létrehozott egy újat (`ContainerCreating` → `Running`). Közben a Service a megmaradt Podra irányította a forgalmat, így az alkalmazás az Nginxen keresztül végig elérhető maradt.

### Nginx frontend Pod törlése
<!-- TODO: docs/08-nginx-*.txt -->
Az Nginx Pod törlése után a ReplicaSet néhány másodperc alatt új Podot indított, amely a ConfigMapből ugyanazt a konfigurációt és HTML-t kapta meg. Mivel az Nginxből egy replika fut, a csere idejére (néhány mp) a frontend nem volt elérhető, utána újra működött.

### Kérdések

**Mi a Deployment szerepe?**
A Deployment az alkalmazás kívánt állapotát írja le deklaratívan (milyen image, hány replika, milyen beállításokkal), és ezt ReplicaSeteken keresztül tartja fenn. Ő kezeli a frissítéseket is: az image vagy a Pod template változásakor új ReplicaSetet hoz létre, és fokozatosan átállítja rá a Podokat (rolling update), szükség esetén visszaállítható (rollback).

**Mi a ReplicaSet szerepe?**
A ReplicaSet biztosítja, hogy a címkeválasztójának (selector) megfelelő Podokból mindig pontosan a megadott számú fusson. Ha egy Pod eltűnik, újat indít; ha túl sok van, törli a felesleget. Közvetlenül ritkán kezeljük, a Deployment hozza létre és kezeli.

**Mi a Service szerepe?**
A Service állandó virtuális IP-címet és DNS nevet (pl. `python-backend`) ad egy változó Podhalmaznak, és elosztja a kéréseket a selectorának megfelelő, *ready* állapotú Podok között. Így a kliensnek (Nginx, load generator) nem kell ismernie a folyamatosan változó Pod IP-címeket. A ClusterIP típus csak a klaszteren belülről érhető el, a NodePort minden node egy adott portján kívülről is.

**Miért nem rontja el véglegesen az alkalmazást egy Pod törlése?**
Mert a kívánt állapot (pl. 2 replika) a Deploymentben és a ReplicaSetben van leírva, nem a Podban. A ReplicaSet controller észreveszi az eltérést, és új Podot indít. A Service közben automatikusan kiveszi a törölt Podot a végpontok közül, és csak akkor teszi be az újat, amikor a readiness probe szerint kész – így a kérések a működő Podokhoz kerülnek.

**Mi történik a HPA által beállított replikaszámmal, ha egy Python Pod törlődik?**
Semmi: a HPA a Deployment `replicas` mezőjét állítja (kívánt állapot), a Pod törlése ezt nem módosítja. A ReplicaSet a kívánt számra pótolja a hiányzó Podot. A HPA a következő ciklusban a mért CPU alapján dönt tovább, a pótlás miatt nem skáláz fel. <!-- TODO: docs/08-python-after.txt HPA sora -->

---

## Frissítések (PDF 8. fejezet)

### Nginx konfiguráció frissítése
A HTML oldalt módosítottam („Frontend page version: 1" → „2", lásd `k8s/experiments/nginx-configmap-v2.yaml`), alkalmaztam a ConfigMapet, majd újraindítottam a Deploymentet. Az Nginx image-et nem kellett újraépíteni.
<!-- TODO: docs/09-1-*.txt + kép az új oldalról -->

### Python alkalmazás frissítése (1.0 → 2.0, rolling update)
Az `/api/message` üzenetét és a verziót módosítottam, új image-et építettem `varbarna/python-homework:2.0` taggel, majd:
```bash
kubectl set image deployment/python-backend python-backend=varbarna/python-homework:2.0 -n un0ya2
kubectl rollout status deployment/python-backend -n un0ya2
```
A Kubernetes új ReplicaSetet hozott létre, és Podonként cserélte a régieket (a régi ReplicaSet 0 replikára csökkent). A frissítés alatt folyamatosan futó `curl` ciklus végig sikeres választ kapott, a válaszokban a `version` mező fokozatosan váltott `1.0`-ról `2.0`-ra.
<!-- TODO: docs/09-2-*.txt -->

### Load generator konfiguráció frissítése
<!-- TODO: docs/09-3-*.txt: a napló első sora az új paraméterekkel + HPA-hatás -->

---

## 9. Helm

A chart a `helm/webapp/` mappában van (név: `un0ya2hw`), és mind a 8 erőforrást tartalmazza. Minden fontos beállítás a `values.yaml`-ban módosítható (image, replikák, erőforrások, HPA, portok, load-generator paraméterek); a részletes paraméterlista a [`helm/webapp/README.md`](helm/webapp/README.md)-ben található. A namespace-t nem a chart hozza létre, hanem a Helm `--create-namespace` kapcsolója.

Két kényelmi megoldás:
- Az Nginx és a load generator Deploymentjében egy `checksum/config` annotáció van, amely a hozzá tartozó ConfigMap tartalmából számolt hash. Ha a ConfigMap egy `helm upgrade` során megváltozik, a Pod template is megváltozik, ezért a Kubernetes automatikusan újraindítja a Podokat, és azok megkapják az új beállításokat (kézi `rollout restart` nélkül).
- Az Nginx konfigurációjában a backend címe a `values.yaml`-ból jön (`tpl` függvény), így a Service portjának megváltoztatása mindenhol érvényesül.

### Használat
```bash
helm lint ./helm/webapp                                   # A: ellenőrzés
helm template webapp ./helm/webapp --namespace un0ya2     # B: renderelés
./deploy.sh                                               # C: telepítés (vagy frissítés)
helm list -n un0ya2                                       # D: release vizsgálata
helm status webapp -n un0ya2
helm get values webapp -n un0ya2
# E: módosítás a values.yaml-ban, majd újra:
./deploy.sh
helm uninstall webapp -n un0ya2                           # F: eltávolítás
```

A `deploy.sh` ellenőrzi, hogy telepítve van-e a Helm; ha a release még nem létezik, `helm install --create-namespace`-szel telepít, ha már létezik, `helm upgrade`-del frissít, végül kiírja a release állapotát és az erőforrásokat. A namespace (`NAMESPACE`) és a release neve (`RELEASE`) környezeti változóval felülírható.

**Megjegyzés:** a Helm telepítés előtt törölni kellett a korábban `kubectl apply`-jal létrehozott erőforrásokat, mert a Helm nem veszi át azokat, amelyeket nem ő hozott létre („invalid ownership metadata").

### Mit töröl a `helm uninstall`?
A release összes erőforrását, amit a chart létrehozott: a 3 Deploymentet (és velük a ReplicaSeteket és Podokat), a 2 Service-t, a 2 ConfigMapet és a HPA-t, valamint a release előzményeit tároló Secreteket. **A namespace megmarad**, mert nem a chart része (a `--create-namespace` csak létrehozza, a Helm nem kezeli), így a benne lévő, nem a Helm által kezelt objektumok (pl. `kube-root-ca.crt`) is megmaradnak. Az alkalmazás ugyanazzal a `./deploy.sh` paranccsal újra telepíthető.

<!-- TODO: docs/10-*.txt részletei: lint, install, upgrade (REVISION 2), history, uninstall, reinstall -->

---

## 10. Teszteredmények

| # | Teszt | Várt eredmény | Eredmény | Bizonyíték |
|---|---|---|---|---|
| 1 | Frontend elérése | Az Nginx visszaadja a HTML oldalt | <!-- ✅ --> | `docs/06-frontend-html.txt`, `docs/06-frontend-*.png` |
| 2 | `/api/message` hívása | A Python JSON-t ad vissza | | `docs/06-api-message.txt` |
| 3 | `/api/info` ismételt hívása | Különböző backend hostnevek | | `docs/06-api-info-hostnames.txt` |
| 4 | `/api/compute` hívása | CPU-igényes számítás lefut | | `docs/06-api-compute.txt` |
| 5 | Backend replikák | Legalább 2 Python Pod fut | | `docs/06-get-all.txt` |
| 6 | Erőforrás-fogyasztás | CPU és memória metrikák elérhetők | | `docs/06-top-pods-idle.txt`, `docs/06-top-nodes.txt` |
| 7 | Terhelés növelése | Nő a Python CPU-használata | | `docs/07-medium.txt`, `docs/07-B-top-pods-high.txt` |
| 8 | HPA megfigyelése | A replikák száma nő, legfeljebb 5-ig | | `docs/07-B-high.txt`, `docs/07-B-describe-hpa.txt` |
| 9 | Terhelés csökkentése | A replikák száma visszaáll 2-re | | `docs/07-C-scaledown.txt` |
| 10 | Python Pod törlése | Új Pod jön létre | | `docs/08-python-*.txt` |
| 11 | Nginx Pod törlése | Új Pod jön létre | | `docs/08-nginx-*.txt` |
| 12 | ConfigMap módosítása | Az új konfiguráció érvényesül | | `docs/09-1-*.txt`, `docs/09-3-*.txt` |
| 13 | Python image frissítése | Rolling update történik | | `docs/09-2-*.txt` |
| 14 | Telepítés Helm-mel | Minden erőforrás települ | | `docs/10-C-install.txt` |
| 15 | Frissítés Helm-mel | A konfigurációs változás érvényesül | | `docs/10-E-*.txt` |
| 16 | Eltávolítás Helm-mel | A release törlődik | | `docs/10-F-uninstall.txt` |

### Képernyőképek
<!-- TODO: ide kerülnek a képek, pl.:
![Működő frontend](docs/06-frontend-info.png)
![HPA felskálázás](docs/07-B-hpa-watch.png)
![Helm install](docs/10-C-install.png)
-->
