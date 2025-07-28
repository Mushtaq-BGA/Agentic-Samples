#!/bin/bash

# Weather MCP Server Startup Script with Full Paths
echo "🌤️ Starting Weather MCP Server..."
echo "📍 Working directory: /home/ubuntu/demo3"

# Change to the correct directory
cd /home/ubuntu/demo3

# Disable proxy for local connections
unset http_proxy
unset https_proxy
unset HTTP_PROXY
unset HTTPS_PROXY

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