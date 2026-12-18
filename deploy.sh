#!/usr/bin/env bash
# ------------------------------------------------------------------
#  deploy.sh – a teljes alkalmazás telepítése vagy frissítése Helm-mel
#  Használat:   ./deploy.sh                 (install vagy upgrade)
#               ./deploy.sh --set hpa.maxReplicas=4   (extra helm paraméterek)
# ------------------------------------------------------------------
set -euo pipefail

RELEASE="${RELEASE:-webapp}"
NAMESPACE="${NAMESPACE:-un0ya2}"     # a Neptun-kód (kisbetűvel)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHART="${SCRIPT_DIR}/helm/webapp"

# 1. Telepítve van-e a Helm?
if ! command -v helm >/dev/null 2>&1; then
  echo "HIBA: a Helm nincs telepítve (https://helm.sh/docs/intro/install/)" >&2
  exit 1
fi
echo ">> Helm verzió: $(helm version --short)"

# 2-3. Install, ha a release még nem létezik; upgrade, ha már létezik
if helm status "$RELEASE" --namespace "$NAMESPACE" >/dev/null 2>&1; then
  echo ">> A(z) '$RELEASE' release már létezik a(z) '$NAMESPACE' namespace-ben -> UPGRADE"
  helm upgrade "$RELEASE" "$CHART" --namespace "$NAMESPACE" "$@"
else
  echo ">> A(z) '$RELEASE' release még nem létezik -> INSTALL"
  helm install "$RELEASE" "$CHART" --namespace "$NAMESPACE" --create-namespace "$@"
fi

# 5. A release állapotának kiírása
echo
echo ">> Helm release státusz:"
helm status "$RELEASE" --namespace "$NAMESPACE"
echo
echo ">> Erőforrások a(z) '$NAMESPACE' namespace-ben:"
kubectl get all,configmap,hpa --namespace "$NAMESPACE"
