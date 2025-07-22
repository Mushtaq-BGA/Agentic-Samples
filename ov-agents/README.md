# OV-Agents: OpenVINO AI Agent Demo

A demonstration of AI agents using OpenVINO Model Server (OVMS) with Gradio UI interface.

## Features

🤖 **AI Agent with Tools**
- Weather information retrieval via MCP (Model Context Protocol)
- File system operations
- Real-time chat interface

🎨 **Modern Gradio UI**
- Side-by-side layout with conversation and input panels
- Compact status and features display
- Example queries for quick testing
- Responsive design with custom CSS

⚙️ **Flexible Architecture**
- OpenVINO Model Server integration
- MCP server support (SSE and STDIO)
- Configurable proxy settings
- Command-line and UI modes

## Quick Start

1. **Start the weather MCP server:**
   ```bash
   ./start_weather_server.sh
   ```

2. **Launch the UI:**
   ```bash
   ./start_ui.sh
   ```

3. **Access the interface:**
   Open http://127.0.0.1:7860 in your browser

## Configuration

### Command Line Options

- `--no-ui`: Run in command line mode
- `--model`: Specify model name (default: Qwen/Qwen3-8B)
- `--base-url`: OpenAI API base URL (default: http://localhost:8000/v3)
- `--mcp-server-url`: MCP server URL (default: http://localhost:8001/sse)
- `--stream`: Enable streaming output
- `--skip-mcp`: Skip MCP server connections
- `--verbose`: Show detailed logging
- `--no-proxy`: Disable proxy for local connections

### Environment Setup

See `RUN_INSTRUCTIONS.md` for detailed setup instructions.

## File Structure

- `main.py` - Main application with Gradio UI
- `main_backup.py` - Backup version
- `start_ui.sh` - UI launcher script
- `start_weather_server.sh` - Weather MCP server launcher
- `pyproject.toml` - Python project configuration
- `requirements.txt` - Python dependencies
- `test_gradio.py` - Gradio test script

## Dependencies

Install dependencies using:
```bash
pip install -r requirements.txt
```

Or with uv:
```bash
uv sync
```

## Architecture

The application uses:
- **OpenVINO Model Server** for AI model inference
- **MCP (Model Context Protocol)** for tool integration
- **Gradio** for the web interface
- **Agents library** for orchestration

## Development

This project is part of the AI-samples repository demonstrating various AI integration patterns and UI implementations.
