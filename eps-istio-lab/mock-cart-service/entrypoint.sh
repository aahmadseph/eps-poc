#!/bin/sh
# Mock Cart Service — sits idle, you exec into it to test calls
echo "=== Mock Cart Service ==="
echo "This pod simulates Cart Service calling Profile Service."
echo ""
echo "Usage: kubectl exec into this pod and run:"
echo ""
echo "  # WITHOUT Authorization header (pre EPS-024 — routes to legacy)"
echo "  curl -s http://profile-service.eps-ns.svc.cluster.local:8080/v3/accounts/123 | jq ."
echo ""
echo "  # WITH Authorization header (post EPS-024 — routes to secure)"
echo "  curl -s -H 'Authorization: Bearer \$TOKEN' http://profile-service.eps-ns.svc.cluster.local:8080/v3/accounts/123 | jq ."
echo ""
echo "Waiting forever so the pod stays running..."
sleep infinity
