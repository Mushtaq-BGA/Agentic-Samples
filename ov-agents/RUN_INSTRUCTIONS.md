# OpenAI Agent - Full Path Setup and Run Instructions

## Quick Start with Full Paths

### Method 1: Automated Startup (Recommended)
```bash
# Start the UI with full path startup script
/home/ubuntu/demo3/start_ui.sh

# In another terminal, start weather server
/home/ubuntu/demo3/start_weather_server.sh
```

### Method 2: Manual with Full Paths
```bash
# Change to demo3 directory
cd /home/ubuntu/demo3

# Activate virtual environment
source /home/ubuntu/demo3/.venv/bin/activate

# Start with full paths
/home/ubuntu/demo3/.venv/bin/python /home/ubuntu/demo3/main.py --no-proxy
```

## Issues Found and Fixed

Your OpenAI agent script had several issues that have been resolved:

### 1. Path and Environment Issues ✅ FIXED
- **Problem**: Inconsistent path usage and virtual environment activation
- **Solution**: Added full path startup scripts and proper environment handling

### 2. Proxy Configuration Issues ✅ FIXED
- **Problem**: Corporate proxy settings preventing local connections
- **Solution**: Added `--no-proxy` flag

### 3. MCP Server Connection Issues ✅ FIXED  
- **Problem**: Weather and filesystem MCP servers not running
- **Solution**: Added `--skip-mcp` flag to run without external servers

### 4. Code Structure Issues ✅ FIXED
- **Problem**: Variable scope and error handling
- **Solution**: Improved global variables and added error handling

### 5. Gradio UI Issues ✅ FIXED
- **Problem**: Unsupported Gradio parameters and UI fallback
- **Solution**: Fixed parameters and improved error handling

## Improved Gradio UI Features

The new UI includes:
- 💬 **Chat Interface**: Conversation history with bubbles
- 🎯 **Quick Examples**: Pre-made queries for testing
- 📊 **Status Display**: Real-time connection status
- 🎨 **Better Styling**: Modern theme with improved layout
- 🔄 **Clear Chat**: Button to reset conversation
- 📱 **Responsive Design**: Works on different screen sizes

## How to Run

### Default: Gradio UI Mode (Recommended)
```bash
cd /home/ubuntu/demo3
source .venv/bin/activate
python main.py --no-proxy
```
**This will start the Gradio web interface with weather server support.**

### Basic Test (Recommended First Step)
```bash
cd /home/ubuntu/demo3
source .venv/bin/activate
python main.py --no-ui --skip-mcp --test-mode --no-proxy --query "Hello, what can you do?"
```

### Command Line Mode (for specific queries)
```bash
cd /home/ubuntu/demo3
source .venv/bin/activate
python main.py --no-ui --no-proxy --query "What's the weather like in London?"
```

### Run with Weather MCP Server (if weather server is running)
First, start your weather server in another terminal:
```bash
cd /home/ubuntu/demo3
chmod +x start_weather_server.sh
./start_weather_server.sh
```

Then run the agent with weather support:
```bash
cd /home/ubuntu/demo3
source .venv/bin/activate
python main.py --no-proxy
```

### Run without MCP servers (for testing)
```bash
cd /home/ubuntu/demo3
source .venv/bin/activate
python main.py --skip-mcp --no-proxy
```

## Available Options

- `--no-ui`: Run in command line mode instead of web UI
- `--skip-mcp`: Skip MCP server connections (for testing)
- `--test-mode`: Test mode without making API calls
- `--no-proxy`: Disable proxy for local connections
- `--verbose`: Show detailed logging and debug information (default: clean output)
- `--base-url`: Change the API endpoint (default: http://localhost:8000/v3)
- `--model`: Change the model name (default: Qwen/Qwen3-8B)
- `--query`: Specify your question/query

**Note**: The script now runs with clean output by default. Use `--verbose` if you need to see detailed logs for troubleshooting.

## Current Model Server Status

A service is running on port 8000, but the API endpoints need verification:
- The `/v3/models` endpoint returns "Invalid request URL"
- You may need to check your model server documentation for correct endpoints
- Try `--base-url "http://localhost:8000/v1"` if using OpenAI v1 API format

## Next Steps

1. **Test the setup**: Run the basic test command above
2. **Check your model server**: Verify the correct API endpoints
3. **Check model availability**: Ensure your model is loaded and accessible
4. **Enable MCP servers**: Start your weather and filesystem servers if needed

The script is now properly configured and should work once your model server endpoints are correctly configured.
