# Files Required for Fresh Kubernetes Deployment

## File Structure
```
ovms-deployment/
├── helm-chart/
│   ├── Chart.yaml
│   ├── values.yaml
│   ├── ovms-config.json
│   └── templates/
│       ├── deployment.yaml
│       ├── service.yaml
│       ├── _helpers.tpl
│       ├── aws_secret.yaml
│       └── azure_secret.yaml
├── ov_pvc.yaml
├── model-download-job.yaml
└── DEPLOYMENT_GUIDE.md
```

## Step-by-Step Deployment Instructions

### 1. Prerequisites Setup
```bash
# Ensure kubectl is configured
kubectl cluster-info

# Install Helm if not present
curl https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash

# Verify cluster has sufficient resources
kubectl top nodes  # Should show 32GB+ RAM, 16+ CPU cores
```

### 2. Create the Deployment Directory
```bash
mkdir -p ovms-deployment/helm-chart/templates
cd ovms-deployment
```

### 3. Copy All Required Files
Copy the following files to your deployment directory:

#### Persistent Volume Claim (ov_pvc.yaml):
```yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: ovms-model-pvc
spec:
  accessModes:
    - ReadWriteOnce
  resources:
    requests:
      storage: 50Gi
```

#### Model Download Job (model-download-job.yaml):
```yaml
apiVersion: batch/v1
kind: Job
metadata:
  name: download-qwen3-model
spec:
  template:
    spec:
      containers:
      - name: model-downloader
        image: openvino/model_server:latest
        command: ["/ovms/bin/ovms"]
        args: [
          "--pull",
          "--source_model", "OpenVINO/Qwen3-8B-int4-cw-ov", 
          "--model_repository_path", "/models",
          "--model_name", "qwen3-8b"
        ]
        volumeMounts:
        - name: models
          mountPath: "/models"
      volumes:
      - name: models
        persistentVolumeClaim:
          claimName: ovms-model-pvc
      restartPolicy: Never
```

#### OVMS Configuration (ovms-config.json):
```json
{
  "model_config_list": [],
  "mediapipe_config_list": [
    {
      "name": "qwen3-8b",
      "base_path": "/models/OpenVINO/Qwen3-8B-int4-cw-ov"
    }
  ]
}
```

### 4. Deploy Step by Step

#### Step 1: Create Storage
```bash
kubectl apply -f ov_pvc.yaml
kubectl get pvc  # Verify PVC is Bound
```

#### Step 2: Download Model
```bash
kubectl apply -f model-download-job.yaml
kubectl wait --for=condition=complete job/download-qwen3-model --timeout=1800s
kubectl logs job/download-qwen3-model -f  # Monitor progress
```

#### Step 3: Create ConfigMap
```bash
kubectl create configmap ovms-config --from-file=config.json=ovms-config.json
```

#### Step 4: Deploy OVMS
```bash
cd helm-chart
helm install qwen3-ovms . -f values.yaml
```

#### Step 5: Verify Deployment
```bash
kubectl get pods -l release=qwen3-ovms
kubectl logs -l release=qwen3-ovms
```

### 5. Test the Model
```bash
# Port forward
kubectl port-forward service/qwen3-ovms 8081:8080 &

# Test request
curl -X POST http://localhost:8081/v3/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "qwen3-8b",
    "messages": [{"role": "user", "content": "Hello!"}],
    "max_tokens": 100
  }'
```

## Key Configuration Points

1. **Storage**: 50GB PVC for model files
2. **Resources**: 32GB RAM, 16 CPU cores minimum
3. **Model Path**: `/models/OpenVINO/Qwen3-8B-int4-cw-ov`
4. **API Endpoints**: 
   - gRPC: Port 9000 → 8080
   - REST: Port 8080 → 8081

## Troubleshooting

- **Pod crashes**: Check resource limits and availability
- **Model not loading**: Verify model downloaded completely and ConfigMap exists
- **Network issues**: Ensure cluster can access Hugging Face (huggingface.co)