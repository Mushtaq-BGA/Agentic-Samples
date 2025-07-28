"""
Streamlit-based AI Agent Interface
Better UI alternative to Gradio with superior loading states and UX
"""

import streamlit as st
import asyncio
import os
import sys
import platform
import logging
import warnings
from typing import List
import time

# Same suppression setup as main.py
warnings.filterwarnings("ignore")
logging.disable(logging.CRITICAL)

for logger_name in [
    "httpx", "httpcore", "anyio", "agents", "openai", "streamlit", 
    "urllib3", "requests", "websockets", "mcp", "asyncio"
]:
    logging.getLogger(logger_name).setLevel(logging.CRITICAL)
    logging.getLogger(logger_name).disabled = True

class DevNull:
    def write(self, msg): pass
    def flush(self): pass

# Import the same components as main.py
from openai import AsyncOpenAI
from agents import Agent, Runner, RunConfig
from agents.mcp import MCPServerSse, MCPServerStdio
from agents.model_settings import ModelSettings

# Same setup as main.py
API_KEY = "not_used"
os.environ["ACCUWEATHER_API_KEY"] = "w9I2q1u7O3SAh0SmuH1xG7frTj1ACAtc"
RunConfig.tracing_disabled = True

# Initialize session state
if 'messages' not in st.session_state:
    st.session_state.messages = []
if 'agent_initialized' not in st.session_state:
    st.session_state.agent_initialized = False

@st.cache_resource
def initialize_agent():
    """Initialize the agent once and cache it"""
    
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
            "stderr": "pipe",
            "stdout": "pipe"
        }
    )
    
    # Weather MCP Server
    weather_server = MCPServerSse(
        name="SSE Python Server",
        params={"url": "http://localhost:8001/sse"}
    )
    
    # Filesystem MCP Server
    fs_server = MCPServerStdio(
        client_session_timeout_seconds=30,
        name="FS MCP Server",
        params={
            "command": "/usr/bin/npx", 
            "args": ["-y", "@modelcontextprotocol/server-filesystem", "/tmp"], 
            "stderr": "pipe",
            "stdout": "pipe"
        }
    )
    
    client = AsyncOpenAI(base_url="http://localhost:8002/v3", api_key=API_KEY)
    
    class OVMSModelProvider:
        def get_model(self, _):
            from agents import OpenAIChatCompletionsModel
            return OpenAIChatCompletionsModel(model="Qwen/Qwen3-8B", openai_client=client)

    agent = Agent(
        name="Assistant",
        mcp_servers=[fs_server, weather_server, postgres_server],
        model_settings=ModelSettings(tool_choice="auto", temperature=0.0),
    )
    
    return agent, [fs_server, weather_server, postgres_server], OVMSModelProvider()

async def run_agent_async(agent, servers, model_provider, query):
    """Run the agent with proper connection handling"""
    original_stderr = sys.stderr
    sys.stderr = DevNull()
    
    try:
        # Connect to servers
        for server in servers:
            if server:
                try:
                    await server.connect()
                except:
                    pass
        
        result = await Runner.run(
            starting_agent=agent,
            input=query,
            run_config=RunConfig(model_provider=model_provider, tracing_disabled=True)
        )
        return result.final_output
    except Exception as e:
        return f"Error: {str(e)}"
    finally:
        sys.stderr = original_stderr

def run_agent_sync(agent, servers, model_provider, query):
    """Synchronous wrapper for Streamlit"""
    try:
        loop = asyncio.new_event_loop()
        asyncio.set_event_loop(loop)
        return loop.run_until_complete(run_agent_async(agent, servers, model_provider, query))
    except Exception as e:
        return f"Error: {str(e)}"

# Streamlit UI Configuration
st.set_page_config(
    page_title="🤖 Agentic Assistant",
    page_icon="🤖",
    layout="wide",
    initial_sidebar_state="collapsed"
)

# Custom CSS for better styling
st.markdown("""
<style>
    .main > div {
        padding-top: 1rem;
    }
    .stChatMessage {
        background-color: #f8f9fa;
        border-radius: 10px;
        padding: 1rem;
        margin: 0.5rem 0;
    }
    .user-message {
        background-color: #e3f2fd !important;
        margin-left: 2rem;
    }
    .assistant-message {
        background-color: #f1f8e9 !important;
        margin-right: 2rem;
    }
    .loading-indicator {
        display: flex;
        align-items: center;
        gap: 10px;
        padding: 1rem;
        background-color: #fff3cd;
        border-radius: 10px;
        border-left: 4px solid #ffc107;
    }
    .status-badge {
        display: inline-block;
        padding: 0.25rem 0.75rem;
        border-radius: 1rem;
        font-size: 0.875rem;
        font-weight: 500;
    }
    .status-ready { background-color: #d4edda; color: #155724; }
    .status-processing { background-color: #fff3cd; color: #856404; }
    .stButton > button {
        border-radius: 8px;
        border: 1px solid #dee2e6;
        background-color: #f8f9fa;
        transition: all 0.2s;
    }
    .stButton > button:hover {
        background-color: #e9ecef;
        border-color: #adb5bd;
    }
</style>
""", unsafe_allow_html=True)

# Header
st.markdown("# 🤖 Agentic Assistant")
st.markdown("### AI Agent with Weather, Database & File System Capabilities")

# Initialize agent
if not st.session_state.agent_initialized:
    with st.spinner("🔧 Initializing AI Agent..."):
        try:
            agent, servers, model_provider = initialize_agent()
            st.session_state.agent = agent
            st.session_state.servers = servers
            st.session_state.model_provider = model_provider
            st.session_state.agent_initialized = True
            st.success("✅ Agent initialized successfully!")
        except Exception as e:
            st.error(f"❌ Failed to initialize agent: {str(e)}")
            st.stop()

# Sidebar with examples and status
with st.sidebar:
    st.markdown("### 💡 Example Queries")
    examples = [
        "What's the weather like in Bengaluru?",
        "What tables are available in the database?", 
        "Show me all employees from the database",
        "List files in /tmp directory",
        "What can you help me with?"
    ]
    
    for example in examples:
        if st.button(example, key=f"example_{hash(example)}", use_container_width=True):
            st.session_state.messages.append({"role": "user", "content": example})
            st.rerun()
    
    st.markdown("---")
    st.markdown("### 🔧 System Status")
    st.markdown('<span class="status-badge status-ready">🟢 Ready</span>', unsafe_allow_html=True)
    st.markdown("**Features:**")
    st.markdown("- 🌤️ Weather Data")
    st.markdown("- 📁 File System")
    st.markdown("- 🗄️ PostgreSQL")
    st.markdown("- 💬 Interactive Chat")

# Main chat interface
col1, col2 = st.columns([3, 1])

with col1:
    # Display chat messages
    for message in st.session_state.messages:
        with st.chat_message(message["role"]):
            st.markdown(message["content"])
    
    # Chat input
    if prompt := st.chat_input("Ask me about weather, database queries, files, or anything else..."):
        # Add user message
        st.session_state.messages.append({"role": "user", "content": prompt})
        
        # Display user message
        with st.chat_message("user"):
            st.markdown(prompt)
        
        # Get agent response with loading indicator
        with st.chat_message("assistant"):
            with st.spinner("🤔 Thinking..."):
                # Show a nice loading message
                loading_placeholder = st.empty()
                loading_placeholder.markdown(
                    '<div class="loading-indicator">⏳ Processing your request...</div>', 
                    unsafe_allow_html=True
                )
                
                # Get response
                response = run_agent_sync(
                    st.session_state.agent, 
                    st.session_state.servers, 
                    st.session_state.model_provider, 
                    prompt
                )
                
                # Clear loading and show response
                loading_placeholder.empty()
                st.markdown(response)
        
        # Add assistant response to history
        st.session_state.messages.append({"role": "assistant", "content": response})

with col2:
    st.markdown("### ⚡ Quick Actions")
    
    if st.button("🗑️ Clear Chat", use_container_width=True):
        st.session_state.messages = []
        st.rerun()
    
    if st.button("🔄 Refresh Agent", use_container_width=True):
        st.session_state.agent_initialized = False
        st.rerun()
    
    st.markdown("---")
    st.markdown("### 📊 Chat Stats")
    st.metric("Messages", len(st.session_state.messages))
    st.metric("Conversations", len([m for m in st.session_state.messages if m["role"] == "user"]))

# Footer
st.markdown("---")
st.markdown(
    '<div style="text-align: center; color: #6c757d; font-size: 0.875rem;">'
    '🚀 Powered by OpenVINO Model Server • Built with Streamlit'
    '</div>', 
    unsafe_allow_html=True
)
