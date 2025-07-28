#!/bin/bash

# Agentic Assistant UI Startup Script
# Generic script that works from any cloned location

# Get the directory where this script is located
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "🚀 Starting Agentic Assistant UI..."
echo "📍 Working directory: $SCRIPT_DIR"

# set any environment variables needed
export ACCUWEATHER_API_KEY='w9I2q1u7O3SAh0SmuH1xG7frTj1ACAtc'

# Change to the script's directory
cd "$SCRIPT_DIR"

# Check if virtual environment exists
if [ ! -d "$SCRIPT_DIR/.venv" ]; then
    echo "❌ Virtual environment not found at $SCRIPT_DIR/.venv"
    echo "Please create the virtual environment first using: uv venv"
    exit 1
fi

# Activate virtual environment
echo "🔧 Activating virtual environment..."
source "$SCRIPT_DIR/.venv/bin/activate"

# Check if activation was successful
if [ "$VIRTUAL_ENV" != "$SCRIPT_DIR/.venv" ]; then
    echo "❌ Failed to activate virtual environment"
    exit 1
fi

echo "✅ Virtual environment activated: $VIRTUAL_ENV"

# Check and install requirements
echo "📦 Checking and installing requirements..."
if [ -f "$SCRIPT_DIR/pyproject.toml" ]; then
    echo "🔧 Installing dependencies using uv sync..."
    uv sync
    if [ $? -ne 0 ]; then
        echo "❌ Failed to install dependencies with uv sync"
        echo "💡 Trying with pip install..."
        if [ -f "$SCRIPT_DIR/requirements.txt" ]; then
            pip install -r "$SCRIPT_DIR/requirements.txt"
        else
            echo "❌ No requirements.txt found for pip fallback"
            exit 1
        fi
    fi
elif [ -f "$SCRIPT_DIR/requirements.txt" ]; then
    echo "🔧 Installing dependencies using pip..."
    pip install -r "$SCRIPT_DIR/requirements.txt"
    if [ $? -ne 0 ]; then
        echo "❌ Failed to install requirements"
        exit 1
    fi
else
    echo "⚠️ No pyproject.toml or requirements.txt found. Proceeding without installing dependencies..."
fi

echo "✅ Dependencies check completed"

# Check and setup model
echo "🤖 Checking and setting up model..."
if [ ! -d "$SCRIPT_DIR/models" ] || [ ! -f "$SCRIPT_DIR/models/config.json" ]; then
    echo "🔧 Setting up model infrastructure..."
    
    # Download export model script
    echo "📥 Downloading model export script..."
    curl -fsSL https://raw.githubusercontent.com/openvinotoolkit/model_server/refs/heads/releases/2025/2/demos/common/export_models/export_model.py -o export_model.py
    if [ $? -ne 0 ]; then
        echo "❌ Failed to download export model script"
        exit 1
    fi
    
    # Install model export requirements
    echo "📦 Installing model export requirements..."
    uv pip install --index-strategy unsafe-best-match -r https://raw.githubusercontent.com/openvinotoolkit/model_server/refs/heads/releases/2025/2/demos/common/export_models/requirements.txt
    if [ $? -ne 0 ]; then
        echo "❌ Failed to install model export requirements"
        exit 1
    fi
    
    # Create models directory
    echo "📁 Creating models directory..."
    mkdir -p models
    
    # Export the model
    echo "🔄 Exporting Qwen3-8B model (this may take a while)..."
    "$SCRIPT_DIR/.venv/bin/python" export_model.py text_generation \
        --source_model Qwen/Qwen3-8B \
        --weight-format int8 \
        --config_file_path models/config.json \
        --model_repository_path models \
        --tools_model_type qwen3 \
        --overwrite_models \
        --enable_prefix_caching
    
    if [ $? -ne 0 ]; then
        echo "❌ Failed to export model"
        exit 1
    fi
    
    echo "✅ Model export completed"
else
    echo "✅ Model already exists, skipping setup"
fi

# Check if Docker is running and start model server
echo "� Checking Docker and starting model server..."
if command -v docker &> /dev/null; then
    if docker info &> /dev/null; then
        # Check if model server is already running
        if ! docker ps | grep -q "openvino/model_server.*8002"; then
            echo "🚀 Starting OpenVINO Model Server..."
            docker run -d --rm --name ovms_qwen3 \
                -p 8002:8002 \
                -v "$(pwd)/models:/models:ro" \
                openvino/model_server:2025.2.1 \
                --rest_port 8002 \
                --model_path /models/Qwen/Qwen3-8B \
                --model_name Qwen/Qwen3-8B
            
            if [ $? -eq 0 ]; then
                echo "✅ Model server started on port 8002"
                # Wait a moment for the server to initialize
                sleep 5
            else
                echo "❌ Failed to start model server"
                exit 1
            fi
        else
            echo "✅ Model server already running on port 8002"
        fi
    else
        echo "❌ Docker is installed but not running. Please start Docker service."
        exit 1
    fi
else
    echo "❌ Docker not found. Please install Docker to run the model server."
    exit 1
fi

# Check and install Node.js if needed
echo "🔍 Checking for Node.js..."
if ! command -v node &> /dev/null || ! command -v npm &> /dev/null; then
    echo "❌ Node.js not found. Installing Node.js..."
    
    # Check if we're on Ubuntu/Debian
    if command -v apt-get &> /dev/null; then
        echo "🔧 Installing Node.js via NodeSource repository..."
        curl -fsSL https://deb.nodesource.com/setup_lts.x | sudo -E bash -
        sudo apt-get install -y nodejs
    # Check if we're on CentOS/RHEL/Fedora
    elif command -v yum &> /dev/null; then
        echo "🔧 Installing Node.js via NodeSource repository..."
        curl -fsSL https://rpm.nodesource.com/setup_lts.x | sudo bash -
        sudo yum install -y nodejs
    # Check if we're on Alpine
    elif command -v apk &> /dev/null; then
        echo "🔧 Installing Node.js via apk..."
        sudo apk add --update nodejs npm
    else
        echo "❌ Unsupported package manager. Please install Node.js manually."
        echo "💡 Visit: https://nodejs.org/en/download/"
        exit 1
    fi
    
    # Verify installation
    if command -v node &> /dev/null && command -v npm &> /dev/null; then
        echo "✅ Node.js successfully installed"
        echo "📦 Node.js version: $(node --version)"
        echo "📦 npm version: $(npm --version)"
    else
        echo "❌ Failed to install Node.js"
        exit 1
    fi
else
    echo "✅ Node.js already installed"
    echo "📦 Node.js version: $(node --version)"
    echo "📦 npm version: $(npm --version)"
fi

# Check if main.py exists
if [ ! -f "$SCRIPT_DIR/main.py" ]; then
    echo "❌ main.py not found at $SCRIPT_DIR/main.py"
    exit 1
fi

# Start the application with full path to Python
echo "🚀 Starting Gradio UI..."
echo "🌐 Will be available at: http://127.0.0.1:7860"
echo "💡 Use Ctrl+C to stop the server"
echo ""

# Run the application with relative paths (MCP servers enabled by default)
"$SCRIPT_DIR/.venv/bin/python" "$SCRIPT_DIR/main.py" "$@"
