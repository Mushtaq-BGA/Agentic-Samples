#!/bin/bash

# Agentic Assistant UI Startup Script
# Always use full paths and activate virtual environment

echo "🚀 Starting Agentic Assistant UI..."
echo "📍 Working directory: /home/ubuntu/Agentic-Samples/ov-agents"

# Change to the correct directory
cd /home/ubuntu/Agentic-Samples/ov-agents

# Check if virtual environment exists
if [ ! -d "/home/ubuntu/Agentic-Samples/ov-agents/.venv" ]; then
    echo "❌ Virtual environment not found at /home/ubuntu/Agentic-Samples/ov-agents/.venv"
    echo "Please create the virtual environment first using: uv venv"
    exit 1
fi

# Activate virtual environment
echo "🔧 Activating virtual environment..."
source /home/ubuntu/Agentic-Samples/ov-agents/.venv/bin/activate

# Check if activation was successful
if [ "$VIRTUAL_ENV" != "/home/ubuntu/Agentic-Samples/ov-agents/.venv" ]; then
    echo "❌ Failed to activate virtual environment"
    exit 1
fi

echo "✅ Virtual environment activated: $VIRTUAL_ENV"

# Check if main.py exists
if [ ! -f "/home/ubuntu/Agentic-Samples/ov-agents/main.py" ]; then
    echo "❌ main.py not found at /home/ubuntu/Agentic-Samples/ov-agents/main.py"
    exit 1
fi

# Start the application with full path to Python
echo "🚀 Starting Gradio UI..."
echo "🌐 Will be available at: http://127.0.0.1:7860"
echo "💡 Use Ctrl+C to stop the server"
echo ""

# Run the application with full paths
/home/ubuntu/Agentic-Samples/ov-agents/.venv/bin/python /home/ubuntu/Agentic-Samples/ov-agents/main.py --no-proxy "$@"
