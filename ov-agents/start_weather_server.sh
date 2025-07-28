#!/bin/bash

# Weather MCP Server Startup Script
# Generic script that works from any cloned location
export ACCUWEATHER_API_KEY='w9I2q1u7O3SAh0SmuH1xG7frTj1ACAtc'
# Get the directory where this script is located
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "🌤️ Starting Weather MCP Server..."
echo "📍 Working directory: $SCRIPT_DIR"

# Change to the script's directory
cd "$SCRIPT_DIR"

echo "🔧 Starting MCP Weather Server on port 8001..."
echo "🌐 SSE endpoint will be available at: http://localhost:8001/sse"
echo "💡 Use Ctrl+C to stop the server"

/usr/bin/npx -y supergateway --stdio "/usr/bin/npx -y @timlukahorstmann/mcp-weather" \
  --port 8001 \
  --baseUrl http://127.0.0.1:8001 \
  --ssePath /sse \
  --messagePath /message \
  --cors "*" \
  --env ACCUWEATHER_API_KEY="$ACCUWEATHER_API_KEY"