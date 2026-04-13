#!/bin/bash
# Deploy the real-services POC to minikube.
# Prerequisites: minikube running (eps-zero-trust profile), Istio installed.
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
POC_DIR="$SCRIPT_DIR/.."

echo "=== Step 1: Generate JWT keys (if missing) ==="
if [ ! -f "$POC_DIR/keys/private.pem" ]; then
    bash "$SCRIPT_DIR/generate-jwt.sh"
else
    echo "Keys already exist. Skipping. (Delete keys/ to regenerate)"
fi

echo ""
echo "=== Step 2: Create namespace ==="
kubectl apply -f "$POC_DIR/k8s/00-namespace.yaml"
kubectl label namespace eps-real-ns istio-injection=enabled --overwrite

echo ""
echo "=== Step 3: Deploy infrastructure (MySQL, Redis) ==="
kubectl apply -f "$POC_DIR/k8s/01-infra.yaml"
echo "Waiting for MySQL to be ready..."
kubectl wait --for=condition=ready pod -l app=mysql -n eps-real-ns --timeout=120s
echo "Waiting for Redis to be ready..."
kubectl wait --for=condition=ready pod -l app=redis -n eps-real-ns --timeout=60s

echo ""
echo "=== Step 4: Deploy JWKS server ==="
kubectl apply -f "$POC_DIR/k8s/06-jwks-server.yaml"
kubectl wait --for=condition=ready pod -l app=jwks-server -n eps-real-ns --timeout=60s

echo ""
echo "=== Step 5: Deploy Profile Service (legacy + secure) ==="
kubectl apply -f "$POC_DIR/k8s/02-profile-service-legacy.yaml"
kubectl apply -f "$POC_DIR/k8s/03-profile-service-secure.yaml"
kubectl apply -f "$POC_DIR/k8s/04-profile-service-svc.yaml"

echo ""
echo "=== Step 6: Deploy Cart Service ==="
kubectl apply -f "$POC_DIR/k8s/05-cart-service.yaml"

echo ""
echo "=== Step 7: Deploy test client ==="
kubectl apply -f "$POC_DIR/k8s/07-test-client.yaml"

echo ""
echo "=== Step 8: Wait for Java services to start ==="
echo "(This takes 60-90s for Spring Boot startup...)"
kubectl wait --for=condition=ready pod -l app=profile-service -n eps-real-ns --timeout=180s || echo "WARN: profile-service-legacy not ready yet"
kubectl wait --for=condition=ready pod -l app=profile-service-secure -n eps-real-ns --timeout=180s || echo "WARN: profile-service-secure not ready yet"
kubectl wait --for=condition=ready pod -l app=cart-service -n eps-real-ns --timeout=180s || echo "WARN: cart-service not ready yet"
kubectl wait --for=condition=ready pod -l app=test-client -n eps-real-ns --timeout=60s

echo ""
echo "=== Step 9: Apply Istio routing rules ==="
kubectl apply -f "$POC_DIR/istio/"

echo ""
echo "=== Deployment complete ==="
kubectl get pods -n eps-real-ns
echo ""
echo "=== Test commands ==="
echo ""
echo "# 1. Exec into test client:"
echo "kubectl exec -it deploy/test-client -n eps-real-ns -- sh"
echo ""
echo "# 2. Test WITHOUT auth (should hit legacy profile-service):"
echo "curl -s http://profile-service.eps-real-ns.svc.cluster.local:8080/actuator/health | jq ."
echo ""
echo "# 3. Test WITH auth (should hit secure profile-service, validated by Istio + sephora-auth-commons):"
echo "TOKEN=\$(cat keys/test-token.txt)"
echo "curl -s -H \"Authorization: Bearer \$TOKEN\" http://profile-service.eps-real-ns.svc.cluster.local:8080/v3/accounts/123 | jq ."
echo ""
echo "# 4. Test cart → profile flow (cart auto-propagates auth via sephora-auth-commons):"
echo "curl -s -H \"Authorization: Bearer \$TOKEN\" http://cart-service.eps-real-ns.svc.cluster.local:8080/cart-service/actuator/health | jq ."
