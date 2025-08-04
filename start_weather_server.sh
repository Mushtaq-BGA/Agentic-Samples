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

echo "🔧 Starting MCP Weather Server on port 8080..."
echo "🌐 SSE endpoint will be available at: http://localhost:8080/sse"
echo "💡 Use Ctrl+C to stop the server"

/usr/bin/npx -y supergateway --stdio "/usr/bin/npx -y @timlukahorstmann/mcp-weather" \
  --port 8080 \
  --baseUrl http://127.0.0.1:8080 \
  --ssePath /sse \
  --messagePath /message \
  --cors "*" \
  --env ACCUWEATHER_API_KEY="$ACCUWEATHER_API_KEY"