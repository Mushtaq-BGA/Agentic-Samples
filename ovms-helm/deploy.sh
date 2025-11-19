#!/bin/bash

# OVMS Qwen3-8B Deployment Script
set -e

echo "Starting OVMS Qwen3-8B deployment..."

# Check prerequisites
echo "Checking prerequisites..."
kubectl cluster-info > /dev/null || { echo "kubectl not configured. Please configure kubectl first."; exit 1; }
helm version > /dev/null || { echo "Helm not installed. Please install Helm 3.x"; exit 1; }

# Step 1: Create PVC
echo "Step 1: Creating Persistent Volume Claim..."
kubectl apply -f ov_pvc.yaml
kubectl wait --for=condition=Bound pvc/ovms-model-pvc --timeout=300s

# Step 2: Download model
echo "Step 2: Downloading model (this may take 10-15 minutes)..."
kubectl apply -f model-download-job.yaml
kubectl wait --for=condition=complete job/download-qwen3-model --timeout=1800s

echo "Model download completed. Checking download status..."
kubectl logs job/download-qwen3-model | tail -10

# Step 3: Create ConfigMap
echo "Step 3: Creating OVMS configuration..."
kubectl create configmap ovms-config --from-file=config.json=helm-chart/ovms-config.json --dry-run=client -o yaml | kubectl apply -f -

# Step 4: Deploy OVMS
echo "Step 4: Deploying OVMS..."
cd helm-chart
helm upgrade --install qwen3-ovms . -f values.yaml

# Step 5: Wait for deployment
echo "Step 5: Waiting for deployment to be ready..."
kubectl wait --for=condition=available deployment/qwen3-ovms --timeout=300s

echo "Deployment completed successfully!"
echo ""
echo "To test the deployment:"
echo "1. kubectl port-forward service/qwen3-ovms 8081:8080 &"
echo "2. curl -X POST http://localhost:8081/v3/chat/completions \\"
echo "     -H 'Content-Type: application/json' \\"
echo "     -d '{\"model\": \"qwen3-8b\", \"messages\": [{\"role\": \"user\", \"content\": \"Hello!\"}], \"max_tokens\": 100}'"
