#!/usr/bin/env bash
set -euo pipefail

CLUSTER_NAME="argocd-test"
NAMESPACE="argocd"
APP_NAME="guestbook"

echo "=== Creating kind cluster: $CLUSTER_NAME ==="
kind create cluster --name "$CLUSTER_NAME" --wait 60s

echo ""
echo "=== Installing Argo CD into namespace: $NAMESPACE ==="
kubectl create namespace "$NAMESPACE"
kubectl apply -n "$NAMESPACE" \
  -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml \
  --server-side=true --force-conflicts

echo ""
echo "=== Waiting for all Argo CD deployments to be ready ==="
kubectl wait --for=condition=available deployment -n "$NAMESPACE" --all --timeout=180s

echo ""
echo "=== Retrieving admin password ==="
ADMIN_PASS=$(kubectl -n "$NAMESPACE" get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d)
echo "Admin password: $ADMIN_PASS"

echo ""
echo "=== Starting port-forward (background) ==="
kubectl port-forward svc/argocd-server -n "$NAMESPACE" 8080:443 >/dev/null 2>&1 &
PF_PID=$!
echo "Port-forward PID: $PF_PID"
sleep 3

echo ""
echo "=== Logging in with argocd CLI ==="
argocd login localhost:8080 --username admin --password "$ADMIN_PASS" --insecure --grpc-web

echo ""
echo "=== Creating sample app: $APP_NAME ==="
argocd app create "$APP_NAME" \
  --repo https://github.com/argoproj/argocd-example-apps.git \
  --path guestbook \
  --dest-server https://kubernetes.default.svc \
  --dest-namespace default \
  --sync-policy automated \
  --grpc-web

echo ""
echo "=== Waiting for app to sync ==="
argocd app wait "$APP_NAME" --sync --health --timeout 120 --grpc-web

echo ""
echo "============================================"
echo "Argo CD testbed is ready!"
echo "  UI:       https://localhost:8080"
echo "  User:     admin"
echo "  Password: $ADMIN_PASS"
echo "============================================"
echo ""
echo "Run: ./test-refresh-api.sh"
