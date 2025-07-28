from __future__ import annotations

import asyncio
import os
import sys
import platform
import logging
import warnings
from typing import List

# Comprehensive logging suppression
warnings.filterwarnings("ignore")
logging.disable(logging.CRITICAL)  # Disable all logging

# Suppress specific loggers
for logger_name in [
    "httpx", "httpcore", "anyio", "agents", "openai", "gradio", 
    "urllib3", "requests", "websockets", "mcp", "asyncio",
    "h11", "httpcore._async", "httpcore._sync"
]:
    logging.getLogger(logger_name).setLevel(logging.CRITICAL)
    logging.getLogger(logger_name).disabled = True

# Redirect stderr to suppress underlying C library warnings
class DevNull:
    def write(self, msg):
        pass
    def flush(self):
        pass

# Store original stderr for potential restoration
original_stderr = sys.stderr

from openai import AsyncOpenAI
from agents import Agent, Runner, RunConfig
from agents.mcp import MCPServerSse, MCPServerStdio
from agents.model_settings import ModelSettings
import argparse
import gradio as gr

from openai.types.responses import ResponseTextDeltaEvent
from agents import (
    Agent,
    Model,
    ModelProvider,
    OpenAIChatCompletionsModel,
    RunConfig,
    Runner,
    ItemHelpers,
)

API_KEY = "not_used"

# Set environment variables to suppress warnings
os.environ["PYTHONWARNINGS"] = "ignore"
os.environ["TOKENIZERS_PARALLELISM"] = "false"
os.environ["TF_CPP_MIN_LOG_LEVEL"] = "3"  # Suppress TensorFlow logs
os.environ["TRANSFORMERS_VERBOSITY"] = "error"

# Set AccuWeather API key for weather MCP server
os.environ["ACCUWEATHER_API_KEY"] = "w9I2q1u7O3SAh0SmuH1xG7frTj1ACAtc"

RunConfig.tracing_disabled = True  # Disable tracing for cleaner output

async def run(query, agent, OVMS_MODEL_PROVIDER, stream: bool = False):
    global fs_server, weather_server, postgres_server
    try:
        if fs_server:
            await fs_server.connect()
        if weather_server:
            await weather_server.connect()
        if postgres_server:
            await postgres_server.connect()
    except Exception as e:
        # Completely suppress any connection messages
        pass
    
    print(f"\n\nRunning: {query}")
    if stream:
        result = Runner.run_streamed(starting_agent=agent, input=query, run_config=RunConfig(model_provider=OVMS_MODEL_PROVIDER, tracing_disabled=True))
        print("=== Stream run starting ===")

        async for event in result.stream_events():
            # Print text deltas as they come in
            if event.type == "raw_response_event" and isinstance(event.data, ResponseTextDeltaEvent):
                print(event.data.delta, end="", flush=True)
            # When the agent updates, print that
            elif event.type == "agent_updated_stream_event":
                print(f"Agent updated: {event.new_agent.name}")
                continue
            # When tool events occur, print details
            elif event.type == "run_item_stream_event":
                if event.item.type == "tool_call_item":
                    print(f"\n-- Tool '{event.item.raw_item.name}' was called with arguments: {event.item.raw_item.arguments}. Call id: {event.item.raw_item.call_id}")
                elif event.item.type == "tool_call_output_item":
                    print(f"\n-- Tool output:\n {event.item.raw_item}\n\n")
                else:
                    pass  # Ignore other event types

        print("\n=== Stream run complete ===")
    else: 
        result = await Runner.run(starting_agent=agent, input=query, run_config=RunConfig(model_provider=OVMS_MODEL_PROVIDER, tracing_disabled=True))
        print(result.final_output)


if __name__ == "__main__":
    print("Script starting...")  # Debug print
    parser = argparse.ArgumentParser(description="Run OpenAI Agent with optional query.")
    parser.add_argument("--query", type=str, default="What can you help me with?", help="Query to pass to the agent (only used with --no-ui)")
    parser.add_argument("--model", type=str, default="Qwen/Qwen3-8B", help="Model name to use")
    parser.add_argument("--base-url", type=str, default="http://localhost:8002/v3", help="Base URL for the OpenAI API")
    parser.add_argument("--mcp-server-url", type=str, default="http://localhost:8001/sse", help="URL for the MCP server (if using SSE)")
    parser.add_argument("--stream", action="store_true", help="Stream output from the agent")
    parser.add_argument("--no-ui", action="store_true", help="Run in command line mode instead of Gradio UI")
    parser.add_argument("--skip-mcp", action="store_true", help="Skip MCP server connections for testing")
    parser.add_argument("--test-mode", action="store_true", help="Test mode - don't make actual API calls")
    parser.add_argument("--verbose", action="store_true", help="Show detailed logging and debug information")
    args = parser.parse_args()
    print("Args parsed...")  # Debug print
    
    # Print usage info if no specific mode is chosen
    if not args.no_ui and not args.test_mode:
        if not args.verbose:
            print("🤖 OpenAI Agent - Starting in UI mode")
            print("💡 Use --no-ui for command line mode or --help for options")
    
    # Set logging levels based on verbose flag
    if not args.verbose:
        # Additional suppression for any remaining loggers
        logging.disable(logging.CRITICAL)
        os.environ["PYTHONWARNINGS"] = "ignore"
        
        # Suppress specific environment warnings
        os.environ["TOKENIZERS_PARALLELISM"] = "false"
        
        # Additional logger suppression
        for logger_name in [
            "httpx", "httpcore", "anyio", "agents", "openai", "gradio",
            "urllib3", "requests", "websockets", "mcp", "asyncio",
            "h11", "httpcore._async", "httpcore._sync", "mcp.client",
            "agents.mcp", "agents.run", "uvicorn", "fastapi"
        ]:
            logging.getLogger(logger_name).setLevel(logging.CRITICAL)
            logging.getLogger(logger_name).disabled = True
    else:
        # Restore stderr for verbose mode
        sys.stderr = original_stderr
    
    # Initialize global server variables
    global fs_server, weather_server, postgres_server
    
    # Initialize MCP servers only if not skipping
    if args.skip_mcp:
        # print("Skipping MCP server initialization")  # Suppressed for cleaner output
        fs_server = None
        weather_server = None
        postgres_server = None
    else:
        # PostgreSQL MCP Server
        postgres_server = MCPServerStdio(
            name="PostgreSQL MCP Server",
            client_session_timeout_seconds=300,
            params={
                "command": "uv",
                "args": ["run", "postgres-mcp", "--access-mode=unrestricted"],
                "env": {
                    "DATABASE_URI": "postgresql://postgres:postgres123@127.0.0.1:5432/postgres"
                },
                "stderr": "pipe",  # Suppress stderr output
                "stdout": "pipe"   # Suppress stdout output
            }
        )
        
        if platform.system() == "Windows":
            weather_server = MCPServerStdio(
                name="Weather MCP Server",
                client_session_timeout_seconds=300,
                params={"command": "/home/ubuntu/Agentic-Samples/ov-agents/.venv/bin/python", "args": ["-m", "mcp_weather_server"]}
            )
        else:
            # print(f"Using SSE weather MCP server at: {args.mcp_server_url}")  # Suppressed
            weather_server = MCPServerSse(
                name="SSE Python Server",
                params={ "url": args.mcp_server_url}
            )
        # print("Setting up filesystem MCP server for /tmp directory")  # Suppressed
        fs_server = MCPServerStdio(
                client_session_timeout_seconds=30,
                name="FS MCP Server",
                params={
                    "command": "/usr/bin/npx", 
                    "args": ["-y", "@modelcontextprotocol/server-filesystem", "/tmp"], 
                    "stderr": "pipe",  # Suppress stderr output
                    "stdout": "pipe"   # Suppress stdout output
                }
        )
    client = AsyncOpenAI(base_url=args.base_url, api_key=API_KEY)

    class OVMSModelProvider(ModelProvider):
        def get_model(self, _) -> Model:
            return OpenAIChatCompletionsModel(model=args.model, openai_client=client)

    OVMS_MODEL_PROVIDER = OVMSModelProvider()

    agent = Agent(
        name="Assistant",
        mcp_servers=[server for server in [fs_server, weather_server, postgres_server] if server is not None],
        model_settings=ModelSettings(tool_choice="auto", temperature=0.0),
    )
    print("Agent created...")  # Debug print
    # Async run function
    async def run_agent(query):
        # Temporarily suppress stderr only during connection attempts
        original_stderr_local = sys.stderr
        if not args.verbose:
            sys.stderr = DevNull()
        
        try:
            if fs_server:
                await fs_server.connect()
            if weather_server:
                await weather_server.connect()
            if postgres_server:
                await postgres_server.connect()
        except Exception as e:
            # Completely suppress connection errors
            pass
        finally:
            # Restore stderr after connection attempts
            sys.stderr = original_stderr_local
        
        result = await Runner.run(
            starting_agent=agent,
            input=query,
            run_config=RunConfig(model_provider=OVMS_MODEL_PROVIDER, tracing_disabled=True)
        )
        return result.final_output
    
    # Synchronous wrapper for Gradio
    def run_agent_sync(query):
        try:
            result = asyncio.run(run_agent(query))
            return result
        except Exception as e:
            if args.verbose:
                return f"Error: {str(e)}"
            else:
                return "Sorry, I encountered an issue processing your request."
    
    # Choose between Gradio UI and command line mode
    if args.no_ui:
        # Run in command line mode
        if args.test_mode:
            print("TEST MODE: Not making actual API calls")
            print(f"Would run query: {args.query}")
            print(f"Model: {args.model}")
            print(f"Base URL: {args.base_url}")
            print("Agent setup completed successfully!")
        else:
            try:
                loop = asyncio.new_event_loop()
                asyncio.set_event_loop(loop)
                loop.run_until_complete(run(args.query, agent, OVMS_MODEL_PROVIDER, args.stream))
            except Exception as e:
                print(f"Error running agent: {e}")
                print(f"Please ensure the model server is running at: {args.base_url}")
                print("You can test connectivity with: curl -X GET {}/models".format(args.base_url.replace('/v3', '')))
                exit(1)
    else:
        # Gradio Interface
        # Disable analytics and external connections 
        import os
        os.environ["GRADIO_ANALYTICS_ENABLED"] = "False"
        os.environ["GRADIO_ANALYTICS_ENABLED"] = "0"
        
        try:
            # Find an available port
            import socket
            def find_free_port(start_port=7860, max_attempts=10):
                for i in range(max_attempts):
                    port = start_port + i
                    try:
                        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
                            s.bind(('127.0.0.1', port))
                            return port
                    except OSError:
                        continue
                raise OSError(f"Cannot find free port in range {start_port}-{start_port + max_attempts - 1}")
            
            available_port = find_free_port()
            
            if not args.verbose:
                print("🚀 Starting Gradio UI...")
                print("🌐 Launching interface...")
                print(f"📍 Access at: http://127.0.0.1:{available_port}")
                print("⚡ Ready for questions!")
            
            print("Creating Gradio interface...")  # Debug print
            
            # Custom CSS for better styling
            custom_css = """
            .container {
                max-width: 1200px !important;
                margin: auto !important;
                padding: 10px !important;
            }
            .chatbot {
                height: 450px !important;
            }
            .footer {
                display: none !important;
            }
            textarea {
                font-size: 14px !important;
                line-height: 1.3 !important;
                padding: 6px !important;
            }
            .gradio-container {
                max-height: 90vh !important;
                overflow: auto !important;
            }
            h1 {
                margin: 10px 0 !important;
                font-size: 1.6rem !important;
            }
            h3 {
                margin: 5px 0 !important;
                font-size: 0.9rem !important;
            }
            .chatbot .message {
                font-size: 12px !important;
            }
            .status-row {
                margin-top: 10px !important;
                gap: 10px !important;
            }
            .status-row .gradio-column {
                min-width: 0 !important;
                flex: 0 1 auto !important;
            }
            .status-row .gradio-row {
                gap: 8px !important;
                align-items: center !important;
            }
            /* Simple, clean loading styles */
            .progress-bar {
                height: 3px !important;
                border-radius: 2px !important;
                background: #f5f5f5 !important;
            }
            .progress-level-inner {
                height: 3px !important;
                border-radius: 2px !important;
                background: #007bff !important;
                transition: width 0.2s ease !important;
            }
            .wrap.progress {
                margin: 8px 0 !important;
                max-width: 250px !important;
            }
            """
            
            # Example queries for quick testing
            examples = [
                ["What's the weather like in Bengaluru?"],
                ["What tables are available in the database?"],
                ["Show me all employees from the database"],
                ["List files in /tmp directory"],
                ["What can you help me with?"]
            ]
            
            # Create the interface using Blocks for more control
            with gr.Blocks(
                title="🤖 Agentic Assistant", 
                css=custom_css,
                theme=gr.themes.Soft()
            ) as interface:
                
                gr.Markdown("""
                # 🤖 Agentic Assistant
                ### AI Agent with Weather & File System Capabilities
                """)
                
                with gr.Row():
                    with gr.Column(scale=3):
                        chatbot = gr.Chatbot(
                            label="Conversation",
                            height=450,
                            show_label=True,
                            container=True,
                            bubble_full_width=False
                        )
                    
                    with gr.Column(scale=2):
                        msg = gr.Textbox(
                            label="Your message",
                            placeholder="Ask me about weather, database queries, files, or anything else...",
                            lines=6,
                            scale=1,
                            container=True
                        )
                        
                        with gr.Row():
                            submit_btn = gr.Button("Send", variant="primary", scale=1)
                            clear_btn = gr.Button("Clear", variant="secondary", scale=1)
                        
                        gr.Markdown("### 💡 Examples")
                        example_buttons = []
                        for example in examples[:3]:  # Show only first 3 examples
                            btn = gr.Button(example[0], size="sm")
                            example_buttons.append((btn, example[0]))
                
                # Bottom row with status and features arranged horizontally
                with gr.Row(elem_classes=["status-row"]):
                    with gr.Column(scale=0, min_width=200):
                        with gr.Row():
                            gr.Markdown("**ℹ️ Status:**")
                            status_display = gr.Markdown("🟡 Ready (First request may take longer)")
                    
                    with gr.Column(scale=0, min_width=400):
                        gr.Markdown("**🔧 Features:** 🌤️Weather  📁Files  🗄️PostgreSQL  💬Chat  🔄Real-time")
                
                # Event handlers  
                def submit_message(message, history):
                    if not message.strip():
                        return history, ""
                    
                    # Add user message and show typing indicator
                    history.append([message, "⋯"])  # Use typing dots instead of None
                    yield history, ""
                    
                    # Get response and update
                    try:
                        response = asyncio.run(run_agent(message))
                        history[-1][1] = response
                    except Exception as e:
                        error_msg = f"Error: {str(e)}" if args.verbose else "Sorry, I encountered an issue processing your request."
                        history[-1][1] = error_msg
                    
                    yield history, ""
                
                def clear_chat():
                    return [], ""  # Also clear the message box
                
                # Wire up the events to show loading animation
                submit_btn.click(
                    submit_message,
                    inputs=[msg, chatbot],
                    outputs=[chatbot, msg],
                    show_progress="full"
                )
                
                msg.submit(
                    submit_message,
                    inputs=[msg, chatbot],
                    outputs=[chatbot, msg],
                    show_progress="full"
                )
                
                clear_btn.click(
                    clear_chat,
                    outputs=[chatbot, msg]
                )
                
                # Wire up example buttons
                for btn, example_text in example_buttons:
                    btn.click(
                        lambda text=example_text: text,
                        inputs=[],
                        outputs=[msg]
                    )
            
            print("Interface created, launching...")  # Debug print
            # Temporarily restore stderr for Gradio launch to see any critical errors
            if not args.verbose:
                sys.stderr = original_stderr
            
            interface.launch(
                server_name="127.0.0.1", 
                server_port=available_port, 
                share=False, 
                inbrowser=False, 
                quiet=not args.verbose  # Only show server info in verbose mode
            )
        except Exception as e:
            print(f"Error launching Gradio UI: {e}")
            if args.verbose:
                import traceback
                traceback.print_exc()
            print("Falling back to command line mode...")
            loop = asyncio.new_event_loop()
            asyncio.set_event_loop(loop)
            loop.run_until_complete(run(args.query, agent, OVMS_MODEL_PROVIDER, args.stream))