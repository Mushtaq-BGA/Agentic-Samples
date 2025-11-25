#!/bin/bash

# OpenVINO Auto Export Setup Script
# This script creates a Python virtual environment and installs required dependencies
# Usage: ./ovautoexport.sh [MODEL_NAME]
# Example: ./ovautoexport.sh TinyLlama/TinyLlama-1.1B-Chat-v1.0

set -e  # Exit on any error

# Configuration
VENV_NAME="ov_export_env"
PYTHON_VERSION="python3"

# Function to show help
show_help() {
    echo "OpenVINO Auto Export Setup Script"
    echo ""
    echo "DESCRIPTION:"
    echo "  This script creates a Python virtual environment, installs OpenVINO dependencies,"
    echo "  and optionally converts a Hugging Face model to OpenVINO format."
    echo ""
    echo "USAGE:"
    echo "  $0 [OPTIONS] [MODEL_NAME]"
    echo ""
    echo "OPTIONS:"
    echo "  -h, --help     Show this help message and exit"
    echo ""
    echo "ARGUMENTS:"
    echo "  MODEL_NAME     Hugging Face model name or path (optional)"
    echo ""
    echo "EXAMPLES:"
    echo "  $0                                           # Setup environment only"
    echo "  $0 TinyLlama/TinyLlama-1.1B-Chat-v1.0      # Setup and convert model"
    echo "  $0 microsoft/DialoGPT-medium                # Setup and convert another model"
    echo "  $0 -h                                       # Show this help"
    echo ""
    echo "OUTPUT:"
    echo "  - Creates virtual environment: ov_export_env/"
    echo "  - Installs: optimum[openvino], openvino-genai, einops, accelerate, bitsandbytes"
    echo "  - Converts model to: MODEL_NAME_ov/ (if model specified)"
    echo ""
}

# Check for help flags
if [[ "$1" == "-h" ]] || [[ "$1" == "--help" ]]; then
    show_help
    exit 0
fi

# Get model name from command line argument
MODEL_NAME="$1"

echo "🚀 Starting OpenVINO Auto Export Setup..."

# Show usage if no model name provided
if [[ -z "$MODEL_NAME" ]]; then
    echo "ℹ️  Usage: $0 <MODEL_NAME>"
    echo "📝 Example: $0 TinyLlama/TinyLlama-1.1B-Chat-v1.0"
    echo "💡 Use $0 -h for detailed help"
    echo "🔄 Running setup only (no model conversion)..."
    echo ""
fi

# Check if Python is available
if ! command -v $PYTHON_VERSION &> /dev/null; then
    echo "❌ Error: $PYTHON_VERSION is not installed or not in PATH"
    exit 1
fi

echo "✅ Python found: $(python3 --version)"

# Create virtual environment if it doesn't exist
if [ ! -d "$VENV_NAME" ]; then
    echo "📦 Creating virtual environment: $VENV_NAME"
    $PYTHON_VERSION -m venv $VENV_NAME
else
    echo "📦 Virtual environment '$VENV_NAME' already exists"
fi

# Activate virtual environment
echo "🔧 Activating virtual environment..."
source $VENV_NAME/bin/activate

# Upgrade pip to latest version
echo "📥 Upgrading pip to latest version..."
pip install --upgrade pip

# Install optimum with OpenVINO support
echo "🔧 Installing optimum[openvino] with eager upgrade strategy..."
pip install --upgrade --upgrade-strategy eager "optimum[openvino]"
pip install openvino-genai

# Install additional common dependencies for model conversion
echo "📦 Installing additional common dependencies..."
pip install einops accelerate bitsandbytes

echo "✅ Dependencies installed successfully!"
echo ""

# Model conversion section
if [[ -n "$MODEL_NAME" ]]; then
    echo "🤖 Model Conversion"
    echo "==================="
    echo ""
    
    # Generate output directory name from model name
    output_dir=$(echo "$MODEL_NAME" | sed 's/[\/:]/_/g' | sed 's/-/_/g')_ov
    
    echo "🔄 Converting model: $MODEL_NAME"
    echo "📂 Output directory: $output_dir"
    echo "⚙️  Using int8 weight format..."
    echo ""
    
    if optimum-cli export openvino --model "$MODEL_NAME" --weight-format int8 --trust-remote-code "$output_dir"; then
        echo ""
        echo "✅ Model conversion completed successfully!"
        echo "📁 Model saved to: $output_dir"
    else
        echo ""
        echo "❌ Model conversion failed. Please check the model name and try again."
        exit 1
    fi
else
    echo "⏭️  No model specified for conversion."
    echo ""
    echo "💡 To convert a model, run:"
    echo "   $0 MODEL_NAME"
    echo "   Example: $0 TinyLlama/TinyLlama-1.1B-Chat-v1.0"
fi

echo ""
echo "✅ Setup completed successfully!"
echo "💡 To activate the environment manually, run:"
echo "   source $VENV_NAME/bin/activate"
echo ""
echo "🎯 Environment is ready for OpenVINO model export tasks"
