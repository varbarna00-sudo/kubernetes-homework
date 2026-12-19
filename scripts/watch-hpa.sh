#!/usr/bin/env bash
NS="${NAMESPACE:-un0ya2}"
NAME="${1:?Add meg a kimenet nevét, pl. 07-B-high}"
MINUTES="${2:-5}"
EVERY="${3:-20}"
OUTDIR="${OUT:-docs}"
OUTFILE="${OUTDIR}/${NAME}.txt"
mkdir -p "$OUTDIR"
END=$(( $(date +%s) + MINUTES * 60 ))

echo "Naplózás ide: $OUTFILE  ($MINUTES percig, ${EVERY} mp-enként). Leállítás: Ctrl+C"
while [ "$(date +%s)" -lt "$END" ]; do
  {
    echo "===================== $(date '+%Y-%m-%d %H:%M:%S') ====================="
    kubectl get hpa python-hpa -n "$NS"
    echo
    kubectl get deployment python-backend -n "$NS"
    echo
    kubectl top pods -n "$NS" 2>&1
    echo
  } | tee -a "$OUTFILE"
  sleep "$EVERY"
done
echo "Kész: $OUTFILE"
