from __future__ import annotations
import socket
import asyncio
import os
import platform
from typing import List
import argparse
import sys

from openai import AsyncOpenAI
from openai.types.responses import ResponseTextDeltaEvent
from agents import Agent, Runner, RunConfig
from agents.mcp import MCPServerSse, MCPServerStdio
from agents.model_settings import ModelSettings
from agents import (
    Agent,
    Model,
    ModelProvider,
    OpenAIChatCompletionsModel,
    RunConfig,
    Runner,
    ItemHelpers,
)

# Utility function to check if a server is running on a given host and port
def check_server(host, port, timeout=2):
    try:
        with socket.create_connection((host, port), timeout=timeout):
            return True
    except Exception:
        return False

# Check all model servers before running agent
def check_all_model_servers():
    servers = {
        "llama": ("localhost", 8000),
        "qwen": ("localhost", 8002),
        "phi4": ("localhost", 8003),
    }
    not_running = []
    for name, (host, port) in servers.items():
        if not check_server(host, port):
            not_running.append(f"{name} ({host}:{port})")
    if not_running:
        print("Error: The following model servers are not running:")
        for s in not_running:
            print(f"  - {s}")
        print("\nBefore starting the agent, please ensure all model servers are running via Docker.")
        print("For example, launch each model server with a command like:")
        print("  docker run -p 8000:8000 <llama-server-image>")
        print("  docker run -p 8002:8002 <qwen-server-image>")
        print("  docker run -p 8003:8003 <phi4-server-image>")
        print("Replace <model-server-image> with the correct Docker image for each model.")
        print()
        sys.exit(1)
    else:
        print("All model servers are running.")

API_KEY = "not_used"
env_proxy = {}
http_proxy = os.environ.get("http_proxy")
https_proxy = os.environ.get("https_proxy")
if http_proxy:
    env_proxy["http_proxy"] = http_proxy
if https_proxy:
    env_proxy["https_proxy"] = https_proxy

RunConfig.tracing_disabled = False  # Disable tracing for this example

async def run(query, agent, OVMS_MODEL_PROVIDER, stream: bool = False):
    await fs_server.connect()
    if weather_server is not None:
        await weather_server.connect()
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
    # Check model servers before any agent/server setup
    check_all_model_servers()
    parser = argparse.ArgumentParser(description="Run OpenAI Agent with optional query.")
    parser.add_argument("--query", type=str, default="List files in `/tmp` directory", help="Query to pass to the agent")
    parser.add_argument("-m", "--model-choice", type=str, choices=["qwen", "llama", "phi4"], default="qwen", help="Choose which model to use: 'qwen', 'llama', or 'phi4'")
    parser.add_argument("--weather-server-url", type=str, default="http://localhost:8080/sse", help="URL for the Weather MCP server (if using SSE)")
    parser.add_argument("--skip-weather-mcp", action="store_true", help="Skip Weather MCP server setup and connection")
    args = parser.parse_args()
    weather_server = None
    if not args.skip_weather_mcp:
        if platform.system() == "Windows":
            weather_server = MCPServerStdio(
                name="Weather MCP Server",
                client_session_timeout_seconds=300,
                params={"command": "python", "args": ["-m", "mcp_weather_server"],"env":env_proxy}
            )
        else:
            print("Using SSE weather MCP server")
            weather_server = MCPServerSse(
                name="SSE Python Server",
                params={ "url": args.weather_server_url}
            )
    fs_server = MCPServerStdio(
            client_session_timeout_seconds=30,
            name="FS MCP Server",
            params={"command": "npx", "args": ["-y", "@modelcontextprotocol/server-filesystem", "/tmp"], "env": env_proxy}
    )
    # Set model name and endpoint based on model-choice
    if args.model_choice == "llama":
        model_name = "Llama-3.1-8B-Instruct"
        base_url = "http://localhost:8000/v3"
    elif args.model_choice == "qwen":
        model_name = "Qwen/Qwen3-4B"
        base_url = "http://localhost:8002/v3"
    elif args.model_choice == "phi4":
        model_name = "Phi-4-mini-instruct"
        base_url = "http://localhost:8003/v3"
    client = AsyncOpenAI(base_url=base_url, api_key=API_KEY)

    class OVMSModelProvider(ModelProvider):
        def get_model(self, _) -> Model:
            return OpenAIChatCompletionsModel(model=model_name, openai_client=client)

    OVMS_MODEL_PROVIDER = OVMSModelProvider()

    mcp_servers = [fs_server]
    if weather_server is not None:
        mcp_servers.append(weather_server)
    # Simple heuristic: if the query looks like a general knowledge question, use tool_choice="none"
    general_knowledge_keywords = ["capital", "who is", "what is", "where is", "when was", "define", "explain", "history", "country", "city", "population", "president", "prime minister", "invented", "discovered"]
    query_lower = args.query.lower()
    if any(kw in query_lower for kw in general_knowledge_keywords):
        tool_choice = "none"
    else:
        tool_choice = "auto"
    agent = Agent(
        name="Assistant",
        mcp_servers=mcp_servers,
        model_settings=ModelSettings(tool_choice=tool_choice, temperature=0.0, extra_body={"chat_template_kwargs": {"enable_thinking": False}}),
    )
    loop = asyncio.new_event_loop()
    try:
        loop.run_until_complete(run(args.query, agent, OVMS_MODEL_PROVIDER, False))
    finally:
        # Ensure MCP servers are properly disconnected to avoid terminal junk
        try:
            loop.run_until_complete(fs_server.disconnect())
        except Exception:
            pass
        if weather_server is not None:
            try:
                loop.run_until_complete(weather_server.disconnect())
            except Exception:
                pass
        try:
            loop.close()
        except Exception:
            pass