#!/bin/bash

# OVMS Cleanup Script
echo "Cleaning up OVMS deployment..."

helm uninstall qwen3-ovms || true
kubectl delete job download-qwen3-model || true
kubectl delete configmap ovms-config || true

echo "WARNING: This will delete the downloaded model files!"
read -p "Do you want to delete the PVC and model files? (y/N): " -n 1 -r
echo
if [[ $REPLY =~ ^[Yy]$ ]]; then
    kubectl delete pvc ovms-model-pvc
    echo "PVC deleted."
else
    echo "PVC retained. You can reuse it for future deployments."
fi

echo "Cleanup completed."
