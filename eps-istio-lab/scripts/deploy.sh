#!/bin/bash
# Deploy the EPS Zero-Trust Istio Lab
# Usage: ./deploy.sh
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
LAB_DIR="$SCRIPT_DIR/.."
KEY_DIR="$LAB_DIR/keys"
CONTEXT="eps-zero-trust"

echo "=== EPS Zero-Trust Istio Lab — Deploy ==="
echo ""

# Check prerequisites
echo "[1/6] Checking prerequisites..."
kubectl cluster-info --context "$CONTEXT" > /dev/null 2>&1 || { echo "ERROR: minikube cluster not running. Run: minikube start --profile eps-zero-trust"; exit 1; }
istioctl version --remote=false > /dev/null 2>&1 || { echo "ERROR: istioctl not found. Run: brew install istioctl"; exit 1; }

# Generate JWT keys if not present
if [ ! -f "$KEY_DIR/jwks.json" ]; then
    echo "[2/6] Generating JWT keys..."
    "$SCRIPT_DIR/generate-jwt.sh"
else
    echo "[2/6] JWT keys already exist, skipping generation."
fi

echo "[3/6] JWKS already inlined in manifest, skipping."

# Deploy K8s resources
echo "[4/6] Deploying K8s services..."
kubectl apply --context "$CONTEXT" -f "$LAB_DIR/k8s/01-profile-service-legacy.yaml"
kubectl apply --context "$CONTEXT" -f "$LAB_DIR/k8s/02-profile-service-secure.yaml"
kubectl apply --context "$CONTEXT" -f "$LAB_DIR/k8s/03-profile-service-svc.yaml"
kubectl apply --context "$CONTEXT" -f "$LAB_DIR/k8s/04-cart-service.yaml"
kubectl apply --context "$CONTEXT" -f "$LAB_DIR/k8s/05-jwks-server.yaml"

# Restart JWKS server to pick up any ConfigMap changes
kubectl rollout restart deployment/jwks-server -n eps-ns --context "$CONTEXT" 2>/dev/null || true

# Restart istiod to clear its JWKS cache (it inlines JWKS into Envoy sidecar config)
kubectl rollout restart deployment/istiod -n istio-system --context "$CONTEXT" 2>/dev/null || true
kubectl wait --context "$CONTEXT" -n istio-system --for=condition=Ready pod -l app=istiod --timeout=120s 2>/dev/null || true

# Wait for pods
echo "[5/6] Waiting for pods to be ready..."
kubectl wait --context "$CONTEXT" -n eps-ns --for=condition=Ready pod -l app=profile-service --timeout=120s 2>/dev/null || true
kubectl wait --context "$CONTEXT" -n eps-ns --for=condition=Ready pod -l app=profile-service-secure --timeout=120s 2>/dev/null || true
kubectl wait --context "$CONTEXT" -n eps-ns --for=condition=Ready pod -l app=jwks-server --timeout=120s 2>/dev/null || true
kubectl wait --context "$CONTEXT" -n eps-ns --for=condition=Ready pod -l app=cart-service --timeout=120s 2>/dev/null || true

# Deploy Istio CRDs
echo "[6/6] Deploying Istio CRDs..."
kubectl apply --context "$CONTEXT" -f "$LAB_DIR/istio/01-request-authentication.yaml"
kubectl apply --context "$CONTEXT" -f "$LAB_DIR/istio/02-authorization-policy.yaml"
kubectl apply --context "$CONTEXT" -f "$LAB_DIR/istio/03-virtual-service.yaml"

echo ""
echo "=== Deployment complete! ==="
echo ""
kubectl get pods -n eps-ns --context "$CONTEXT"
echo ""
echo "--- Quick Test Commands ---"
echo ""

TOKEN=$(cat "$KEY_DIR/test-token.txt")
echo "# Step into cart-service pod:"
echo "kubectl exec -it -n eps-ns --context $CONTEXT deploy/cart-service -- sh"
echo ""
echo "# INSIDE the pod, test WITHOUT header (should route to LEGACY):"
echo "curl -s http://profile-service.eps-ns.svc.cluster.local:8080/v3/accounts/123"
echo ""
echo "# INSIDE the pod, test WITH header (should route to SECURE):"
echo "curl -s -H 'Authorization: Bearer $TOKEN' http://profile-service.eps-ns.svc.cluster.local:8080/v3/accounts/123"
echo ""
echo "export TOKEN='$TOKEN'"
