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

# Custom CSS for production-quality styling
st.markdown("""
<style>
    /* Global Styles */
    .main {
        padding: 0 !important;
        height: 100vh !important;
        overflow: hidden !important;
    }
    .block-container {
        padding: 0.5rem 1rem !important;
        max-width: 100% !important;
        height: 100vh !important;
        display: flex !important;
        flex-direction: column !important;
    }
    
    /* Header Styles - Compact */
    .app-header {
        background: linear-gradient(135deg, #667eea 0%, #764ba2 100%);
        padding: 0.8rem 1.5rem;
        margin: -0.5rem -1rem 1rem -1rem;
        border-radius: 0 0 15px 15px;
        color: white;
        box-shadow: 0 2px 10px rgba(0,0,0,0.1);
        flex-shrink: 0;
    }
    .app-title {
        font-size: 1.4rem !important;
        font-weight: 700 !important;
        margin: 0 !important;
        text-shadow: 0 1px 2px rgba(0,0,0,0.3);
    }
    .app-subtitle {
        font-size: 0.85rem !important;
        opacity: 0.9;
        margin: 0.3rem 0 0 0 !important;
    }
    
    /* Main Content Area */
    .main-content {
        flex: 1 !important;
        display: flex !important;
        gap: 1rem !important;
        height: calc(100vh - 140px) !important;
        overflow: hidden !important;
    }
    
    /* Card Styles - Compact */
    .feature-card {
        background: white;
        border-radius: 8px;
        padding: 1rem;
        box-shadow: 0 1px 5px rgba(0,0,0,0.1);
        border: 1px solid #e1e5e9;
        height: 100%;
        overflow-y: auto;
    }
    .chat-card {
        background: white;
        border-radius: 8px;
        box-shadow: 0 1px 5px rgba(0,0,0,0.1);
        border: 1px solid #e1e5e9;
        height: 100%;
        display: flex;
        flex-direction: column;
        overflow: hidden;
    }
    
    /* Chat Styles - Fixed Height */
    .chat-header {
        background: #f8f9fa;
        padding: 0.7rem 1rem;
        border-radius: 8px 8px 0 0;
        border-bottom: 1px solid #e1e5e9;
        font-weight: 600;
        color: #495057;
        font-size: 0.9rem;
        flex-shrink: 0;
    }
    .chat-messages {
        flex: 1;
        overflow-y: auto;
        padding: 0.5rem;
        min-height: 0;
    }
    .chat-input-area {
        padding: 0.5rem;
        border-top: 1px solid #e1e5e9;
        background: #f8f9fa;
        border-radius: 0 0 8px 8px;
        flex-shrink: 0;
    }
    
    .stChatMessage {
        background: transparent !important;
        border: none !important;
        padding: 0.3rem 0 !important;
        margin: 0.3rem 0 !important;
    }
    .stChatMessage > div {
        background: #f1f3f4 !important;
        border-radius: 15px !important;
        padding: 0.6rem 0.8rem !important;
        margin: 0 !important;
        max-width: 85% !important;
        font-size: 0.9rem !important;
    }
    .stChatMessage[data-testid="chat-message-user"] > div {
        background: linear-gradient(135deg, #667eea 0%, #764ba2 100%) !important;
        color: white !important;
        margin-left: auto !important;
        margin-right: 0 !important;
    }
    
    /* Button Styles - Compact */
    .stButton > button {
        background: linear-gradient(135deg, #84fab0 0%, #8fd3f4 100%);
        color: white;
        border: none;
        border-radius: 6px;
        padding: 0.4rem 0.8rem;
        font-weight: 600;
        transition: all 0.2s ease;
        box-shadow: 0 1px 4px rgba(132, 250, 176, 0.3);
        font-size: 0.8rem;
        margin: 0.2rem 0;
    }
    .stButton > button:hover {
        transform: translateY(-1px);
        box-shadow: 0 2px 8px rgba(132, 250, 176, 0.4);
    }
    
    /* Status and Metrics - Compact */
    .status-badge {
        background: linear-gradient(135deg, #a8edea 0%, #fed6e3 100%);
        color: #2d3748;
        padding: 0.3rem 0.6rem;
        border-radius: 15px;
        font-size: 0.75rem;
        font-weight: 600;
        display: inline-block;
        margin: 0.3rem 0;
    }
    .metric-card {
        background: linear-gradient(135deg, #ffecd2 0%, #fcb69f 100%);
        border-radius: 6px;
        padding: 0.6rem;
        text-align: center;
        margin: 0.3rem 0;
        box-shadow: 0 1px 4px rgba(252, 182, 159, 0.3);
    }
    .metric-value {
        font-size: 1.2rem;
        font-weight: 700;
        color: #2d3748;
    }
    .metric-label {
        font-size: 0.7rem;
        color: #4a5568;
        margin-top: 0.1rem;
    }
    
    /* Loading Animation - Compact */
    .loading-indicator {
        background: linear-gradient(135deg, #ffeaa7 0%, #fab1a0 100%);
        border-radius: 15px;
        padding: 0.5rem 0.8rem;
        display: flex;
        align-items: center;
        gap: 0.4rem;
        animation: pulse 2s infinite;
        box-shadow: 0 1px 5px rgba(255, 234, 167, 0.4);
        font-size: 0.8rem;
    }
    @keyframes pulse {
        0%, 100% { opacity: 1; }
        50% { opacity: 0.7; }
    }
    
    /* Feature Icons - Compact */
    .feature-icon {
        font-size: 1.5rem;
        margin-bottom: 0.3rem;
        display: block;
    }
    .feature-title {
        font-size: 0.9rem;
        font-weight: 600;
        color: #2d3748;
        margin-bottom: 0.3rem;
    }
    .feature-desc {
        color: #4a5568;
        font-size: 0.75rem;
        line-height: 1.3;
    }
    
    /* Hide Streamlit elements */
    #MainMenu {visibility: hidden;}
    footer {visibility: hidden;}
    .stDeployButton {display:none;}
    header {visibility: hidden;}
    
    /* Input styling - Compact */
    .stChatInput {
        margin: 0 !important;
    }
    .stChatInput > div {
        border-radius: 20px !important;
        border: 1px solid #e1e5e9 !important;
        background: white !important;
        margin: 0 !important;
    }
    .stChatInput > div:focus-within {
        border-color: #667eea !important;
        box-shadow: 0 0 0 2px rgba(102, 126, 234, 0.1) !important;
    }
    
    /* Responsive text sizes */
    h1, h2, h3 {
        margin: 0.3rem 0 !important;
    }
    h3 {
        font-size: 0.9rem !important;
    }
    
    /* Welcome message - Compact */
    .welcome-message {
        text-align: center;
        padding: 1rem;
        color: #6c757d;
    }
    .welcome-icon {
        font-size: 2rem;
        margin-bottom: 0.5rem;
    }
    .welcome-title {
        font-size: 1rem;
        margin: 0.5rem 0;
        font-weight: 600;
    }
    .welcome-desc {
        font-size: 0.8rem;
        margin: 0.3rem 0;
    }
</style>
""", unsafe_allow_html=True)

# Header with gradient background
st.markdown("""
<div class="app-header">
    <div class="app-title">🤖 Agentic Assistant</div>
    <div class="app-subtitle">OpenVINO • Weather • Database • File System</div>
</div>
""", unsafe_allow_html=True)

# Initialize agent
if not st.session_state.agent_initialized:
    with st.spinner("🔧 Initializing AI Agent..."):
        try:
            agent, servers, model_provider = initialize_agent()
            st.session_state.agent = agent
            st.session_state.servers = servers
            st.session_state.model_provider = model_provider
            st.session_state.agent_initialized = True
            st.success("✅ Ready!")
        except Exception as e:
            st.error(f"❌ Failed: {str(e)}")
            st.stop()

# Create main content area with fixed height
st.markdown('<div class="main-content">', unsafe_allow_html=True)

# Main layout with 4 columns optimized for viewport
col1, col2, col3, col4 = st.columns([1, 2.5, 1, 1])

with col1:
    st.markdown("""
    <div class="feature-card">
        <div class="feature-icon">💡</div>
        <div class="feature-title">Examples</div>
        <div class="feature-desc">Quick start queries</div>
    </div>
    """, unsafe_allow_html=True)
    
    examples = [
        ("🌤️", "Weather Bengaluru?"),
        ("🗄️", "Database tables?"), 
        ("👥", "Show employees"),
        ("📁", "List /tmp files"),
        ("❓", "What can you do?")
    ]
    
    for icon, example in examples:
        if st.button(f"{icon} {example}", key=f"example_{hash(example)}", use_container_width=True):
            st.session_state.messages.append({"role": "user", "content": example})
            st.rerun()

with col2:
    # Chat card with proper height management
    st.markdown("""
    <div class="chat-card">
        <div class="chat-header">💬 Conversation</div>
    </div>
    """, unsafe_allow_html=True)
    
    # Chat messages with fixed height
    st.markdown('<div class="chat-messages">', unsafe_allow_html=True)
    chat_container = st.container(height=300)
    with chat_container:
        if not st.session_state.messages:
            st.markdown("""
            <div class="welcome-message">
                <div class="welcome-icon">🤖</div>
                <div class="welcome-title">Welcome to Agentic Assistant!</div>
                <div class="welcome-desc">Ask about weather, database, or files</div>
            </div>
            """, unsafe_allow_html=True)
        
        for message in st.session_state.messages:
            with st.chat_message(message["role"]):
                st.markdown(message["content"])
    st.markdown('</div>', unsafe_allow_html=True)
    
    # Chat input area with fixed position
    st.markdown('<div class="chat-input-area">', unsafe_allow_html=True)
    if prompt := st.chat_input("Type your message..."):
        st.session_state.messages.append({"role": "user", "content": prompt})
        
        with chat_container:
            with st.chat_message("user"):
                st.markdown(prompt)
        
        with chat_container:
            with st.chat_message("assistant"):
                with st.spinner("Processing..."):
                    loading_placeholder = st.empty()
                    loading_placeholder.markdown(
                        '<div class="loading-indicator">⏳ Thinking...</div>', 
                        unsafe_allow_html=True
                    )
                    
                    response = run_agent_sync(
                        st.session_state.agent, 
                        st.session_state.servers, 
                        st.session_state.model_provider, 
                        prompt
                    )
                    
                    loading_placeholder.empty()
                    st.markdown(response)
        
        st.session_state.messages.append({"role": "assistant", "content": response})
        st.rerun()
    st.markdown('</div>', unsafe_allow_html=True)

with col3:
    st.markdown("""
    <div class="feature-card">
        <div class="feature-icon">🔧</div>
        <div class="feature-title">Features</div>
        <div class="feature-desc">System capabilities</div>
    </div>
    """, unsafe_allow_html=True)
    
    st.markdown("""
    <div style="text-align: center; margin: 0.5rem 0;">
        <div class="status-badge">🟢 Online</div>
    </div>
    """, unsafe_allow_html=True)
    
    features = [
        ("🌤️", "Weather", "Live data"),
        ("🗄️", "Database", "PostgreSQL"),
        ("📁", "Files", "Management"),
        ("🔄", "Real-time", "Responses")
    ]
    
    for icon, title, desc in features:
        st.markdown(f"""
        <div style="padding: 0.3rem; margin: 0.3rem 0; background: #f8f9fa; border-radius: 6px; border-left: 2px solid #667eea;">
            <div style="font-weight: 600; font-size: 0.8rem;">{icon} {title}</div>
            <div style="font-size: 0.7rem; color: #6c757d;">{desc}</div>
        </div>
        """, unsafe_allow_html=True)

with col4:
    st.markdown("""
    <div class="feature-card">
        <div class="feature-icon">⚡</div>
        <div class="feature-title">Actions</div>
        <div class="feature-desc">Quick controls</div>
    </div>
    """, unsafe_allow_html=True)
    
    if st.button("🗑️ Clear", use_container_width=True):
        st.session_state.messages = []
        st.rerun()
    
    if st.button("🔄 Restart", use_container_width=True):
        st.session_state.agent_initialized = False
        st.rerun()
    
    st.markdown("### 📊 Stats")
    
    total_messages = len(st.session_state.messages)
    user_questions = len([m for m in st.session_state.messages if m["role"] == "user"])
    
    st.markdown(f"""
    <div class="metric-card">
        <div class="metric-value">{total_messages}</div>
        <div class="metric-label">Messages</div>
    </div>
    """, unsafe_allow_html=True)
    
    st.markdown(f"""
    <div class="metric-card">
        <div class="metric-value">{user_questions}</div>
        <div class="metric-label">Questions</div>
    </div>
    """, unsafe_allow_html=True)

st.markdown('</div>', unsafe_allow_html=True)

# Compact footer
st.markdown("""
<div style="text-align: center; padding: 0.5rem; background: linear-gradient(135deg, #f5f7fa 0%, #c3cfe2 100%); border-radius: 6px; margin-top: 0.5rem;">
    <div style="color: #4a5568; font-size: 0.75rem; font-weight: 500;">
        🚀 OpenVINO • Streamlit • Production Ready
    </div>
</div>
""", unsafe_allow_html=True)
