
from __future__ import annotations
import gradio as gr
import os
from openai import AsyncOpenAI
from agents import Agent, ModelProvider, OpenAIChatCompletionsModel, Runner, RunConfig
from agents.mcp import MCPServerStdio
from agents.model_settings import ModelSettings
import aiohttp
import warnings
import logging
import re
import sys

# Suppress asyncio and aiohttp warnings

# Suppress asyncio, aiohttp, and MCP/anyio warnings
warnings.filterwarnings("ignore", category=RuntimeWarning)
warnings.filterwarnings("ignore", category=UserWarning)

# Custom logging filter to suppress noisy MCP/anyio async errors
class MCPAsyncioFilter(logging.Filter):
    def filter(self, record):
        msg = str(record.getMessage())
        # Suppress known noisy async errors/warnings
        noisy_patterns = [
            r"Attempted to exit cancel scope in a different task than it was entered in",
            r"unhandled errors in a TaskGroup",
            r"Task exception was never retrieved",
            r"BaseExceptionGroup: unhandled errors in a TaskGroup",
            r"GeneratorExit"
        ]
        return not any(re.search(pat, msg) for pat in noisy_patterns)

handler = logging.StreamHandler(sys.stderr)
handler.addFilter(MCPAsyncioFilter())
logging.basicConfig(handlers=[handler], level=logging.ERROR)

API_KEY = "not_used"
env_proxy = {}
http_proxy = os.environ.get("http_proxy")
https_proxy = os.environ.get("https_proxy")
if http_proxy:
    env_proxy["http_proxy"] = http_proxy
if https_proxy:
    env_proxy["https_proxy"] = https_proxy

custom_css = """
body {
    margin: 0 !important;
    padding: 0 !important;
}
.gr-chatbot {
    font-family: 'Fira Mono', 'Consolas', 'Menlo', 'Monaco', monospace !important;
    font-size: 0.90em;
    padding: 0.05em 0.05em;
    margin: 0.05em 0.05em;
    max-width: 380px;
    min-height: 300px;
    box-sizing: border-box;
}
.gr-block.gr-column {
    padding: 0.05em !important;
    margin: 0.05em !important;
}
.gr-chat-input textarea {
    min-height: 26px !important;
    font-size: 0.90em !important;
    margin-top: 0.02em !important;
}
.gr-chat-message {
    padding: 0.10em 0.15em !important;
    margin-bottom: 0.05em !important;
}
#title {
    margin-bottom: 0.05em !important;
    font-size: 0.95em !important;
    padding-top: 0.05em !important;
    padding-bottom: 0.05em !important;
}
.gr-block.gr-row {
    margin-top: 0 !important;
    margin-bottom: 0 !important;
    padding-top: 0 !important;
    padding-bottom: 0 !important;
}
.gr-block.gr-tabs {
    margin-top: 0 !important;
    margin-bottom: 0 !important;
    padding-top: 0 !important;
    padding-bottom: 0 !important;
}
"""

def build_agent_and_provider(model_name, base_url):
    fs_server = MCPServerStdio(
        client_session_timeout_seconds=30,
        name="FS MCP Server",
        params={"command": "npx", "args": ["-y", "@modelcontextprotocol/server-filesystem", "/tmp"], "env": env_proxy}
    )
    client = AsyncOpenAI(base_url=base_url, api_key=API_KEY)
    class OVMSModelProvider(ModelProvider):
        def get_model(self, _) -> Agent:
            return OpenAIChatCompletionsModel(model=model_name, openai_client=client)
    OVMS_MODEL_PROVIDER = OVMSModelProvider()
    
    def get_tool_choice_qwen(message):
        # Qwen always uses auto and extra_body
        return "auto"

    def get_tool_choice_llama(message):
        # Only use tool_choice='auto' for explicit tool queries
        tool_keywords = [
            "list files", "ls", "show files", "directory", "file", "read file", "write file", "delete file", "remove file", "create file", "move file", "copy file", "search file", "find file", "cat ", "touch ", "rm ", "cp ", "mv "
        ]
        msg_lower = message.lower() if isinstance(message, str) else ""
        if any(kw in msg_lower for kw in tool_keywords):
            return "auto"
        return "none"

    def get_tool_choice_phi4(message):
        # Use general knowledge heuristic for phi4
        general_knowledge_keywords = [
            "capital", "who is", "what is", "where is", "when was", "define", "explain", "history", "country", "city", "population", "president", "prime minister", "invented", "discovered",
            "hi", "hello", "hey", "how are you", "greetings", "good morning", "good afternoon", "good evening"
        ]
        msg_lower = message.lower() if isinstance(message, str) else ""
        if any(kw in msg_lower for kw in general_knowledge_keywords):
            return "none"
        return "auto"

    def build_agent(message):
        if model_name == "Qwen/Qwen3-4B":
            model_settings = ModelSettings(tool_choice=get_tool_choice_qwen(message), temperature=0.0, extra_body={"chat_template_kwargs": {"enable_thinking": False}})
        elif model_name == "Llama-3.1-8B-Instruct":
            model_settings = ModelSettings(tool_choice=get_tool_choice_llama(message), temperature=0.0)
        elif model_name == "Phi-4-mini-instruct":
            model_settings = ModelSettings(tool_choice=get_tool_choice_phi4(message), temperature=0.0)
        else:
            model_settings = ModelSettings(tool_choice="auto", temperature=0.0)
        agent = Agent(
            name="Assistant",
            mcp_servers=[fs_server],
            model_settings=model_settings,
        )
        return agent, OVMS_MODEL_PROVIDER, fs_server
    return build_agent

def agent_response_factory(model_name, base_url):
    build_agent = build_agent_and_provider(model_name, base_url)
    async def agent_response(message, history):
        health_url = base_url.replace("/v3", "/v1/config") if base_url.endswith("/v3") else base_url + "/v1/config"
        try:
            async with aiohttp.ClientSession() as session:
                async with session.get(health_url, timeout=3) as resp:
                    if resp.status != 200:
                        logging.error(f"Health check failed for {model_name} at {health_url}: {resp.status}")
                        return f"Model server for '{model_name}' is not reachable at {health_url}."
        except Exception as e:
            logging.error(f"Exception during health check for {model_name} at {health_url}: {e}")
            return f"Model server for '{model_name}' is not reachable at {health_url}. Error: {e}"
        try:
            agent, model_provider, fs_server = build_agent(message)
            await fs_server.connect()
            result = await Runner.run(
                starting_agent=agent,
                input=message,
                run_config=RunConfig(model_provider=model_provider, tracing_disabled=True)
            )
            return result.final_output
        except Exception as e:
            logging.error(f"Exception during agent run for {model_name}: {e}")
            return f"Error: {e}"
    return agent_response

with gr.Blocks(theme="soft", css=custom_css) as demo:
    gr.Markdown("# Agentic Chatbot", elem_id="title")
    with gr.Row():
        with gr.Column(scale=6):
            with gr.Tab("Qwen"):
                gr.ChatInterface(
                    fn=agent_response_factory("Qwen/Qwen3-4B", "http://localhost:8002/v3"),
                    title="Qwen Chatbot",
                    examples=[["List files in /tmp", []], ["What's the capital of France?", []], ["Who is Ada Lovelace?", []]],
                    theme="soft",
                    type="messages",
                )
            with gr.Tab("Llama"):
                gr.ChatInterface(
                    fn=agent_response_factory("Llama-3.1-8B-Instruct", "http://localhost:8000/v3"),
                    title="Llama Chatbot",
                    examples=[["List files in /tmp", []], ["What's the capital of France?", []], ["Who is Ada Lovelace?", []]],
                    theme="soft",
                    type="messages",
                )
            with gr.Tab("Phi4"):
                gr.ChatInterface(
                    fn=agent_response_factory("Phi-4-mini-instruct", "http://localhost:8003/v3"),
                    title="Phi4 Chatbot",
                    examples=[["List files in /tmp", []], ["What's the capital of France?", []], ["Who is Ada Lovelace?", []]],
                    theme="soft",
                    type="messages",
                )
    demo.launch()