#!/bin/bash

# Agentic Assistant UI Startup Script
# Always use full paths and activate virtual environment

echo "🚀 Starting Agentic Assistant UI..."
echo "📍 Working directory: /home/ubuntu/demo3"

# Change to the correct directory
cd /home/ubuntu/demo3

# Check if virtual environment exists
if [ ! -d "/home/ubuntu/demo3/.venv" ]; then
    echo "❌ Virtual environment not found at /home/ubuntu/demo3/.venv"
    echo "Please create the virtual environment first."
    exit 1
fi

# Activate virtual environment
echo "🔧 Activating virtual environment..."
source /home/ubuntu/demo3/.venv/bin/activate

# Check if activation was successful
if [ "$VIRTUAL_ENV" != "/home/ubuntu/demo3/.venv" ]; then
    echo "❌ Failed to activate virtual environment"
    exit 1
fi

echo "✅ Virtual environment activated: $VIRTUAL_ENV"

# Check if main.py exists
if [ ! -f "/home/ubuntu/demo3/main.py" ]; then
    echo "❌ main.py not found at /home/ubuntu/demo3/main.py"
    exit 1
fi

# Start the application with full path to Python
echo "🚀 Starting Gradio UI..."
echo "🌐 Will be available at: http://127.0.0.1:7860"
echo "💡 Use Ctrl+C to stop the server"
echo ""

# Run the application with full paths
/home/ubuntu/demo3/.venv/bin/python /home/ubuntu/demo3/main.py --no-proxy "$@"
