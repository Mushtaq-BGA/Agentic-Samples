# OVMS Qwen3-8B Deployment Package

This package contains all files needed to deploy the Qwen3-8B LLM model using OpenVINO Model Server on Kubernetes.

## Quick Start

```bash
# Make scripts executable
chmod +x deploy.sh cleanup.sh

# Deploy everything automatically
./deploy.sh

# Test the deployment
kubectl port-forward service/qwen3-ovms 8081:8080 &
curl -X POST http://localhost:8081/v3/chat/completions \
  -H "Content-Type: application/json" \
  -d '{"model": "qwen3-8b", "messages": [{"role": "user", "content": "Hello!"}], "max_tokens": 100}'
```

## Manual Deployment

See `DEPLOYMENT_GUIDE.md` for detailed step-by-step instructions.

## Files Included

- `helm-chart/`: Complete Helm chart for OVMS
- `ov_pvc.yaml`: Persistent Volume Claim for model storage
- `model-download-job.yaml`: Kubernetes job to download the model
- `deploy.sh`: Automated deployment script
- `cleanup.sh`: Cleanup script
- `DEPLOYMENT_GUIDE.md`: Detailed deployment guide

## Requirements

- Kubernetes cluster with 32GB+ RAM and 16+ CPU cores
- kubectl configured
- Helm 3.x installed
- 50GB+ storage available
