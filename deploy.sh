set -euo pipefail

RELEASE="${RELEASE:-webapp}"
NAMESPACE="${NAMESPACE:-un0ya2}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHART="${SCRIPT_DIR}/helm/webapp"

if ! command -v helm >/dev/null 2>&1; then
  echo "HIBA: a Helm nincs telepítve (https://helm.sh/docs/intro/install/)" >&2
  exit 1
fi
echo ">> Helm verzió: $(helm version --short)"

if helm status "$RELEASE" --namespace "$NAMESPACE" >/dev/null 2>&1; then
  echo ">> A(z) '$RELEASE' release már létezik a(z) '$NAMESPACE' namespace-ben -> UPGRADE"
  helm upgrade "$RELEASE" "$CHART" --namespace "$NAMESPACE" "$@"
else
  echo ">> A(z) '$RELEASE' release még nem létezik -> INSTALL"
  helm install "$RELEASE" "$CHART" --namespace "$NAMESPACE" --create-namespace "$@"
fi

echo
echo ">> Helm release státusz:"
helm status "$RELEASE" --namespace "$NAMESPACE"
echo
echo ">> Erőforrások a(z) '$NAMESPACE' namespace-ben:"
kubectl get all,configmap,hpa --namespace "$NAMESPACE"
