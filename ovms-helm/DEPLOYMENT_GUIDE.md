# OpenVINO Model Server - Qwen3-8B Deployment Guide

This guide provides step-by-step instructions to deploy the Qwen3-8B LLM model using OpenVINO Model Server on a fresh Kubernetes cluster.

## Prerequisites

- Kubernetes cluster (v1.20+) with at least 32GB RAM and 16 CPU cores
- kubectl configured to access your cluster
- Helm 3.x installed
- At least 50GB storage available for the model

## Required Files

Copy these files to your deployment directory:

### Helm Chart Files
```
ovms/
├── Chart.yaml                    # Helm chart metadata
├── values.yaml                   # Configuration values
├── ovms-config.json              # OVMS MediaPipe configuration
├── templates/
│   ├── deployment.yaml           # Kubernetes deployment
│   ├── service.yaml              # Kubernetes service
│   ├── _helpers.tpl              # Helm template helpers
│   ├── aws_secret.yaml           # AWS credentials (optional)
│   └── azure_secret.yaml         # Azure credentials (optional)
└── README.md                     # Documentation
```

### Additional Files
```
├── ov_pvc.yaml                   # Persistent Volume Claim for models
├── model-download-job.yaml       # Job to download the model
└── DEPLOYMENT_GUIDE.md           # This guide
```

## Step-by-Step Deployment

### Step 1: Create Storage for Models

```bash
# Create PVC for model storage
kubectl apply -f ov_pvc.yaml
```

### Step 2: Download the Model

```bash
# Deploy model download job
kubectl apply -f model-download-job.yaml

# Wait for download completion (may take 10-15 minutes)
kubectl wait --for=condition=complete job/download-qwen3-model --timeout=1800s

# Check download progress
kubectl logs job/download-qwen3-model -f
```

### Step 3: Create OVMS Configuration

```bash
# Create ConfigMap with OVMS configuration
kubectl create configmap ovms-config --from-file=config.json=ovms-config.json
```

### Step 4: Deploy OVMS

```bash
# Install OVMS using Helm
helm install qwen3-ovms . -f values.yaml

# Wait for deployment
kubectl wait --for=condition=available deployment/qwen3-ovms --timeout=300s
```

### Step 5: Verify Deployment

```bash
# Check pod status
kubectl get pods -l release=qwen3-ovms

# Check logs
kubectl logs -l release=qwen3-ovms

# Test the model (port-forward in background)
kubectl port-forward service/qwen3-ovms 8081:8080 &

# Make a test request
curl -X POST http://localhost:8081/v3/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "qwen3-8b",
    "messages": [{"role": "user", "content": "Hello!"}],
    "max_tokens": 100
  }'
```

## Configuration Details

### Model Configuration (ovms-config.json)
- Configures MediaPipe graph for LLM serving
- Points to the downloaded model location
- Enables continuous batching for better performance

### Resource Requirements (values.yaml)
- CPU: 8 cores requested, 16 cores limit
- Memory: 20GB requested, 32GB limit
- Storage: 50GB PVC for model files

### Service Configuration
- gRPC API: Port 9000 (external) → 8080 (internal)
- REST API: Port 8080 (external) → 8081 (internal)
- Service Type: ClusterIP (change to LoadBalancer for external access)

## Customization Options

### Change Service Type for External Access
In `values.yaml`:
```yaml
service_parameters:
  service_type: "LoadBalancer"  # or "NodePort"
```

### Adjust Resource Limits
In `values.yaml`:
```yaml
deployment_parameters:
  resources:
    limits:
      cpu: "32"      # Increase for better performance
      memory: "64Gi"  # Increase for larger models
```

### Use Different Model
1. Update `model-download-job.yaml` with new model URL
2. Update `ovms-config.json` with new model name/path
3. Redeploy following the same steps

## Troubleshooting

### Pod CrashLoopBackOff
- Check resource availability: `kubectl describe node`
- Verify PVC is bound: `kubectl get pvc`
- Check logs: `kubectl logs <pod-name>`

### Model Download Fails
- Check internet connectivity from cluster
- Verify Hugging Face model exists
- Check PVC has sufficient space

### Model Not Loading
- Ensure model downloaded completely
- Check ConfigMap is created correctly
- Verify file permissions in PVC

## API Usage

Once deployed, you can use the model via:

### Chat Completions API (OpenAI Compatible)
```bash
curl -X POST http://<service-ip>:8080/v3/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "qwen3-8b",
    "messages": [
      {"role": "system", "content": "You are a helpful assistant."},
      {"role": "user", "content": "Explain quantum computing briefly."}
    ],
    "max_tokens": 200,
    "temperature": 0.7
  }'
```

### Health Check
```bash
curl http://<service-ip>:8080/v2/health/ready
```

## Cleanup

```bash
# Remove deployment
helm uninstall qwen3-ovms

# Remove ConfigMap
kubectl delete configmap ovms-config

# Remove model download job
kubectl delete job download-qwen3-model

# Remove PVC (WARNING: This deletes the model files)
kubectl delete pvc ovms-model-pvc
```