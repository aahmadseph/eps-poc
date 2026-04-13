#!/bin/bash
# Tear down the real-services POC. Leaves minikube running.
set -e

echo "Deleting namespace eps-real-ns (all resources)..."
kubectl delete namespace eps-real-ns --ignore-not-found
echo "Done. Minikube cluster is still running."
