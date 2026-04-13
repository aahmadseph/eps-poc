#!/bin/bash
# Teardown the EPS Zero-Trust Istio Lab
# Usage: ./teardown.sh
set -e

CONTEXT="eps-zero-trust"

echo "=== Tearing down EPS Istio Lab ==="
kubectl delete namespace eps-ns --context "$CONTEXT" --ignore-not-found
echo ""
echo "Namespace deleted. To fully stop minikube:"
echo "  minikube stop --profile eps-zero-trust"
echo ""
echo "To delete the cluster entirely:"
echo "  minikube delete --profile eps-zero-trust"
