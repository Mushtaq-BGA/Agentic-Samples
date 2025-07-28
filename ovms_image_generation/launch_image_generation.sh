#!/bin/bash

# OVMS Image Generation Complete Setup Script
# Downloads model, starts server, sets up environment, and runs client

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODEL_DIR="$SCRIPT_DIR/models"

echo "🎨 Starting OVMS Image Generation Service..."
echo "📍 Working directory: $SCRIPT_DIR"

# Change to the script's directory
cd "$SCRIPT_DIR"

# Cleanup function
cleanup() {
    echo "🛑 Shutting down..."
    docker stop ovms_image_generation 2>/dev/null || true
    echo "✅ Cleanup completed"
}
trap cleanup EXIT

# Check prerequisitesMS Image Generation Complete Setup Script
# Downloads model, starts server, sets up environment, and runs client

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODEL_DIR="$SCRIPT_DIR/models"

echo "🎨 Starting OVMS Image Generation Service..."

# Cleanup function
cleanup() {
    echo "� Shutting down..."
    docker stop ovms_image_generation 2>/dev/null || true
    echo "✅ Cleanup completed"
}
trap cleanup EXIT

# Check prerequisites
if ! command -v docker &> /dev/null; then
    echo "❌ Docker is required. Please install Docker first."
    exit 1
fi

if ! command -v uv &> /dev/null; then
    echo "❌ uv is required. Install with: curl -LsSf https://astral.sh/uv/install.sh | sh"
    exit 1
fi

# Step 1: Setup model
echo "📥 Step 1: Using existing model..."
mkdir -p models

# Step 2: Start Docker server
echo "🐳 Step 2: Starting OVMS server..."
docker stop ovms_image_generation 2>/dev/null || true
mkdir -p models

docker run -d --rm --user $(id -u):$(id -g) -p 8000:8000 \
  --name ovms_image_generation \
  -v $(pwd)/models:/models/:rw \
  openvino/model_server:2025.2.1 \
    --rest_port 8000 \
    --model_repository_path /models/ \
    --task image_generation \
    --source_model OpenVINO/FLUX.1-schnell-int4-ov

# Step 3: Wait for server
echo "⏳ Step 3: Waiting for server..."
for i in {1..60}; do
    if curl -s http://localhost:8000/health >/dev/null 2>&1; then
        echo "✅ Server ready!"
        break
    fi
    [ $i -eq 30 ] && echo "ℹ️ Still loading..."
    sleep 2
done

# Step 4: Setup Python environment
echo "🐍 Step 4: Setting up Python environment..."
[ ! -d ".venv" ] && uv venv
source .venv/bin/activate
uv pip install openai pillow gradio

# Step 5: Run client
echo "🎨 Step 5: Starting image generation client..."
echo "🌐 Gradio UI will be available at: http://127.0.0.1:7860"
echo "💡 Press Ctrl+C to stop"
echo ""

python client.py