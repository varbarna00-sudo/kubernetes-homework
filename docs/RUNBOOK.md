# Parancslista a 6–10. lépéshez (jump host)

> A kimenetek a jump hoston a `~/un0ya2-out` mappába mentődnek (`$OUT`), a legvégén egyben hozod át őket a saját gépedre.
> Jelölések: 📸 = képernyőképet kell készíteni, 💾 = a kimenet automatikusan mentődik a `$OUT` mappába.
> Minden parancsot a **jump hoston**, a `~/un0ya2-hw` mappában futtass, kivéve ahol **[SAJÁT GÉP]** szerepel.

## Minden új SSH-belépés után futtasd

```bash
cd ~/un0ya2-hw
git pull
export NAMESPACE=un0ya2
export OUT=~/un0ya2-out      # a kimenetek a repón KÍVÜL gyűlnek, így a git pull sosem ütközik
mkdir -p $OUT
NODE_IP=$(kubectl get nodes -o jsonpath='{.items[1].status.addresses[0].address}')
echo "NODE_IP=$NODE_IP"
```

---

## 6. lépés – Első telepítés (PDF 3. fejezet, tesztek 1–5)

```bash
kubectl get svc -A | grep 31427                      # üres kimenet = szabad a port
kubectl get all,configmap,hpa -n un0ya2              # mi van már a namespace-ben?

kubectl apply -f k8s/python-service.yaml -f k8s/python-deployment.yaml
kubectl apply -f k8s/nginx-configmap.yaml -f k8s/nginx-service.yaml -f k8s/nginx-deployment.yaml
kubectl get pods -n un0ya2 -w                        # Ctrl+C, ha mind Running 1/1

kubectl get all -n un0ya2 -o wide | tee $OUT/06-get-all.txt                                   # 💾
curl -s http://$NODE_IP:31427/ | head -20 | tee $OUT/06-frontend-html.txt                     # 💾
curl -s http://$NODE_IP:31427/api/message | tee $OUT/06-api-message.txt; echo                 # 💾
for i in $(seq 1 8); do curl -s http://$NODE_IP:31427/api/info; echo; done | tee $OUT/06-api-info-hostnames.txt   # 💾 ≥2 hostname!
curl -s "http://$NODE_IP:31427/api/compute?seconds=3" | tee $OUT/06-api-compute.txt; echo     # 💾
curl -s http://$NODE_IP:31427/health | tee $OUT/06-health.txt; echo                           # 💾
kubectl top pods -n un0ya2 | tee $OUT/06-top-pods-idle.txt                                    # 💾
kubectl top nodes | tee $OUT/06-top-nodes.txt                                                 # 💾
```

📸 **[SAJÁT GÉP]** SSH-alagút egy új PowerShell ablakban (a `MegAjanlottJegy` mappában), a NODE_IP helyére az IP-címet írd:
```
ssh -i .\kulcs.pem -L 8080:NODE_IP:31427 kube@130.127.132.222
```
Böngésző: http://localhost:8080 → kattints végig a 4 gombot. A képeket mentsd ide: `docs/06-frontend-*.png`.

---

## 7. lépés – Load generator + HPA (PDF 4., 5., 6. fejezet, tesztek 6–9)

### Experiment A – alacsony terhelés, 2 replika marad
```bash
kubectl apply -f k8s/python-hpa.yaml
kubectl apply -f k8s/experiments/load-low.yaml          # load-generator-config = LOW értékek
kubectl apply -f k8s/load-generator-deployment.yaml
sleep 30
kubectl get pods -n un0ya2 | tee $OUT/07-A-pods.txt                                             # 💾
kubectl logs deploy/python-load-generator -n un0ya2 --tail=8 | tee $OUT/07-A-loadgen-logs.txt   # 💾
./scripts/watch-hpa.sh 07-A-low 3                                                               # 💾 REPLICAS = 2
```
> Ha a HPA `TARGETS` oszlopa `<unknown>/50%`, várj 1-2 percet (a metrics-servernek kell egy kis idő).

### Közepes terhelés
```bash
kubectl apply -f k8s/experiments/load-medium.yaml
kubectl rollout restart deployment/python-load-generator -n un0ya2
./scripts/watch-hpa.sh 07-medium 4                                                              # 💾
```

### Experiment B – magas terhelés, felskálázás (max. 5)
Egy **második SSH ablakban** indítsd el élőben: `kubectl get hpa python-hpa -n un0ya2 -w` (📸 erről is jó kép).
```bash
kubectl apply -f k8s/experiments/load-high.yaml
kubectl rollout restart deployment/python-load-generator -n un0ya2
./scripts/watch-hpa.sh 07-B-high 6                                                              # 💾 2 → … → 5
kubectl describe hpa python-hpa -n un0ya2 | tee $OUT/07-B-describe-hpa.txt                      # 💾
kubectl get pods -n un0ya2 -o wide | tee $OUT/07-B-pods-5-replicas.txt                          # 💾
kubectl top pods -n un0ya2 | tee $OUT/07-B-top-pods-high.txt                                    # 💾 📸
kubectl logs deploy/python-load-generator -n un0ya2 --tail=15 | tee $OUT/07-B-loadgen-logs.txt  # 💾 több különböző host!
```

### Experiment C – terhelés csökkentése, vissza 2 replikára
```bash
kubectl apply -f k8s/experiments/load-low.yaml
kubectl rollout restart deployment/python-load-generator -n un0ya2
./scripts/watch-hpa.sh 07-C-scaledown 9                                                         # 💾 5 → … → 2 (kb. 5-7 perc)
kubectl describe hpa python-hpa -n un0ya2 | tee $OUT/07-C-describe-hpa.txt                      # 💾
```
> A leskálázás szándékosan lassú: a HPA alapértelmezésben 5 percig vár (scale-down stabilization window), mielőtt csökkenti a replikák számát.

📸 A `kubectl get hpa -w` ablakról a végén is készíts képet, amin látszik a 2 → 5 → 2 folyamat.

---

## 8. lépés – Hibatűrés (PDF 7. fejezet, tesztek 10–11)

```bash
# Python backend
kubectl get pods -n un0ya2 -l app=python-backend | tee $OUT/08-python-before.txt               # 💾
POD=$(kubectl get pods -n un0ya2 -l app=python-backend -o jsonpath='{.items[0].metadata.name}')
kubectl delete pod $POD -n un0ya2 --wait=false | tee $OUT/08-python-delete.txt                  # 💾
kubectl get pods -n un0ya2 -l app=python-backend | tee -a $OUT/08-python-delete.txt            # 💾 új Pod: ContainerCreating
sleep 20
kubectl get pods -n un0ya2 -l app=python-backend | tee $OUT/08-python-after.txt                # 💾 újra 2 Running
kubectl get endpoints python-backend -n un0ya2 | tee -a $OUT/08-python-after.txt
kubectl get hpa python-hpa -n un0ya2 | tee -a $OUT/08-python-after.txt                         # replikaszám nem változott
for i in $(seq 1 6); do curl -s http://$NODE_IP:31427/api/info; echo; done | tee $OUT/08-python-via-nginx.txt   # 💾

# Nginx frontend
kubectl get pods -n un0ya2 -l app=nginx-frontend | tee $OUT/08-nginx-before.txt                # 💾
NPOD=$(kubectl get pods -n un0ya2 -l app=nginx-frontend -o jsonpath='{.items[0].metadata.name}')
kubectl delete pod $NPOD -n un0ya2 --wait=false | tee $OUT/08-nginx-delete.txt
kubectl get pods -n un0ya2 -l app=nginx-frontend | tee -a $OUT/08-nginx-delete.txt
sleep 15
kubectl get pods -n un0ya2 -l app=nginx-frontend | tee $OUT/08-nginx-after.txt                 # 💾
curl -s -o /dev/null -w "HTTP %{http_code}\n" http://$NODE_IP:31427/ | tee -a $OUT/08-nginx-after.txt
```
> Ha valamelyik Pod törlését élőben is meg akarod mutatni: második ablakban `kubectl get pods -n un0ya2 -w` 📸.

---

## 9. lépés – Frissítések (PDF 8. fejezet, tesztek 12–13)

### 9.1 Nginx ConfigMap (HTML módosítása)
```bash
curl -s http://$NODE_IP:31427/ | grep -i version | tee $OUT/09-1-nginx-before.txt             # 💾 version: 1
kubectl apply -f k8s/experiments/nginx-configmap-v2.yaml | tee $OUT/09-1-nginx-apply.txt
kubectl rollout restart deployment/nginx-frontend -n un0ya2
kubectl rollout status deployment/nginx-frontend -n un0ya2 | tee -a $OUT/09-1-nginx-apply.txt
curl -s http://$NODE_IP:31427/ | grep -i version | tee $OUT/09-1-nginx-after.txt              # 💾 version: 2
```
📸 Böngészőben (alagúton át) az új „v2" oldal.

### 9.2 Python image 1.0 → 2.0 (rolling update)
**[SAJÁT GÉP]** A VS Code-ban az `python-app/app.py`-ban írd át ezt a két sort:
```python
APP_VERSION = os.getenv("APP_VERSION", "2.0")
...
    return jsonify({"message": "Hello from Python! (version 2.0)", "application": "Kubernetes homework"})
```
Majd a Git Bash-ben:
```bash
docker build -t varbarna/python-homework:2.0 ./python-app
docker push varbarna/python-homework:2.0
git add . && git commit -m "Python app version 2.0" && git push
```
**[JUMP HOST]:**
```bash
# a háttérben végig kérdezzük a backendet – így látszik, hogy a frissítés alatt sincs kiesés
(for i in $(seq 1 60); do curl -s http://$NODE_IP:31427/api/info; echo; sleep 1; done > $OUT/09-2-during-rollout.txt) &
kubectl set image deployment/python-backend python-backend=varbarna/python-homework:2.0 -n un0ya2
kubectl rollout status deployment/python-backend -n un0ya2 | tee $OUT/09-2-rollout-status.txt  # 💾
kubectl rollout history deployment/python-backend -n un0ya2 | tee $OUT/09-2-rollout-history.txt # 💾
kubectl get rs -n un0ya2 -l app=python-backend | tee $OUT/09-2-replicasets.txt                  # 💾 régi RS → 0, új RS → N
curl -s http://$NODE_IP:31427/api/message | tee $OUT/09-2-message-v2.txt; echo                 # 💾 "version 2.0"
sleep 45; cat $OUT/09-2-during-rollout.txt                                                       # 💾 1.0 → 2.0 átmenet, hiba nélkül
```

### 9.3 Load-generator ConfigMap módosítása
```bash
kubectl apply -f k8s/experiments/load-medium.yaml
kubectl rollout restart deployment/python-load-generator -n un0ya2
sleep 20
kubectl logs deploy/python-load-generator -n un0ya2 | head -3 | tee $OUT/09-3-loadgen-new-config.txt   # 💾 interval=6.0 duration=2.0
./scripts/watch-hpa.sh 09-3-hpa-effect 4                                                        # 💾
```

---

## 10. lépés – Helm (PDF 9. fejezet, tesztek 14–16)

### Előkészítés: a kézzel telepített erőforrások törlése
A Helm nem veszi át azokat az erőforrásokat, amelyeket korábban `kubectl apply`-jal hoztunk létre („invalid ownership metadata" hiba), ezért előbb töröljük őket:
```bash
kubectl delete -n un0ya2 hpa/python-hpa deploy/python-load-generator deploy/nginx-frontend deploy/python-backend svc/nginx-frontend svc/python-backend cm/nginx-config cm/load-generator-config | tee $OUT/10-0-cleanup-raw.txt
kubectl get all -n un0ya2
```

### A–D: lint, template, install, inspect
```bash
helm lint ./helm/webapp | tee $OUT/10-A-lint.txt                                               # 💾 0 chart(s) failed
helm template webapp ./helm/webapp --namespace un0ya2 | tee $OUT/10-B-template.yaml            # 💾
./deploy.sh | tee $OUT/10-C-install.txt                                                         # 💾 📸 INSTALL
helm list -n un0ya2 | tee $OUT/10-D-list.txt                                                   # 💾
helm status webapp -n un0ya2 | tee $OUT/10-D-status.txt                                        # 💾
helm get values webapp -n un0ya2 --all | tee $OUT/10-D-values.txt                              # 💾
```

### E: módosítás + upgrade
**[SAJÁT GÉP]** A `helm/webapp/values.yaml`-ban: `requestInterval: 1` → `requestInterval: 10`, majd `git commit` + `git push`.
**[JUMP HOST]:**
```bash
git pull
./deploy.sh | tee $OUT/10-E-upgrade.txt                                                         # 💾 📸 UPGRADE, REVISION: 2
helm history webapp -n un0ya2 | tee $OUT/10-E-history.txt                                       # 💾
kubectl get configmap load-generator-config -n un0ya2 -o yaml | grep REQUEST_INTERVAL | tee $OUT/10-E-configmap.txt   # 💾 "10"
sleep 20
kubectl logs deploy/python-load-generator -n un0ya2 | head -2 | tee -a $OUT/10-E-configmap.txt  # 💾 interval=10.0
```
> A load-generator Pod magától újraindul, mert a Deployment template-jében a ConfigMap tartalmából számolt `checksum/config` annotáció van: ha a ConfigMap megváltozik, a Pod template is megváltozik, és a Kubernetes rolling update-et végez.

### F: uninstall + újratelepítés
```bash
helm uninstall webapp -n un0ya2 | tee $OUT/10-F-uninstall.txt                                   # 💾
kubectl get all,configmap,hpa -n un0ya2 | tee -a $OUT/10-F-uninstall.txt                       # csak a kube-root-ca.crt marad
kubectl get namespace un0ya2 | tee -a $OUT/10-F-uninstall.txt                                   # a namespace megmarad!
./deploy.sh | tee $OUT/10-F-reinstall.txt                                                       # 💾 újra INSTALL
```

---

## Kimenetek áthozása a saját gépre
**[SAJÁT GÉP]** Git Bash-ben, a `kubernetes-homework` mappában:
```bash
scp -i ../kulcs.pem "kube@130.127.132.222:~/un0ya2-out/*" docs/
git add docs && git commit -m "Test outputs" && git push
```
