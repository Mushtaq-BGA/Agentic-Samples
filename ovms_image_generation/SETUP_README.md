# OpenVINO Image Generation Setup

This directory contains scripts to set up and run the OpenVINO FLUX.1-schnell image generation service.

## Quick Start

Run the complete setup with a single command:

```bash
./start_image_generation.sh
```

This script will:
1. 🎨 Download the FLUX.1-schnell-int4-ov model automatically (if not present)
2. 🐳 Launch the OpenVINO Model Server with the image generation model
3. 🐍 Set up a Python virtual environment
4. 📦 Install required dependencies (openai, pillow, gradio)
5. 🌐 Launch the Gradio web interface for image generation

## Manual Steps

If you prefer to run components separately:

### 1. Launch Model Server Only
```bash
./launch_image_generation.sh
```

### 2. Set up Python Environment
```bash
uv venv
source .venv/bin/activate
uv pip install openai pillow gradio
```

### 3. Run Client
```bash
python client.py
```

## Requirements

- Docker (for running the model server)
- uv (Python package manager)
- git-lfs (for downloading the model - installed automatically if missing)

## Model Information

- **Model**: FLUX.1-schnell-int4-ov
- **Source**: https://huggingface.co/OpenVINO/FLUX.1-schnell-int4-ov
- **Size**: ~16GB (downloaded automatically on first run)
- **Format**: OpenVINO IR with INT4 quantization

## Ports

- **Model Server**: http://localhost:8000
- **Gradio Interface**: http://localhost:7860

## Troubleshooting

If the server fails to start:
1. Check Docker is running: `docker ps`
2. Check server logs: `docker logs ovms_image_generation`
3. Ensure port 8000 is not in use: `lsof -i :8000`

## Generated Images

Images are saved to the `generated_images/` directory with timestamps.
