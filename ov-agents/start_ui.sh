#!/bin/bash

# Agentic Assistant UI Startup Script
# Generic script that works from any cloned location

# Get the directory where this script is located
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "🚀 Starting Agentic Assistant UI..."
echo "📍 Working directory: $SCRIPT_DIR"

# set any environment variables needed
export ACCUWEATHER_API_KEY='w9I2q1u7O3SAh0SmuH1xG7frTj1ACAtc'

# Change to the script's directory
cd "$SCRIPT_DIR"

# Handle help option before doing anything else
if [[ "$1" == "-h" ]] || [[ "$1" == "--help" ]]; then
    echo ""
    echo "🤖 Agentic Assistant UI Startup Script"
    echo "======================================"
    echo ""
    echo "Usage: $0 [OPTIONS]"
    echo ""
    echo "OPTIONS:"
    echo "  -h, --help          Show this help message"
    echo "  --no-ui             Run in command line mode instead of Gradio UI"
    echo "  --query TEXT        Query to pass to the agent (only used with --no-ui)"
    echo "  --model TEXT        Model name to use (default: Qwen/Qwen3-8B)"
    echo "  --base-url TEXT     Base URL for the OpenAI API (default: http://localhost:8002/v3 or http://localhost:8000/v3 with load balancer)"
    echo "  --stream            Stream output from the agent"
    echo "  --skip-mcp          Skip MCP server connections for testing"
    echo "  --test-mode         Test mode - don't make actual API calls"
    echo "  --verbose           Show detailed logging and debug information"
    echo "  --docker-numa       (Infrastructure only) Setup NUMA-aware Docker deployment and load balancer, do not start UI"
    echo "  --cleanup           Stop all model server and load balancer containers, remove logs and cleanup volumes"
    echo ""
    echo "EXAMPLES:"
    echo "  $0                                    # Start Gradio UI (default)"
    echo "  $0 --no-ui --query \"Hello\"           # Run single query in CLI mode"
    echo "  $0 --verbose                         # Start UI with verbose logging"
    echo "  $0 --streamlit                       # Start Streamlit UI instead"
    echo "  $0 --docker-numa                     # Setup NUMA-aware Docker and load balancer only (no UI)"
    echo "  $0 --cleanup                         # Stop all containers and cleanup logs/volumes"
    echo ""
    echo "FEATURES:"
    echo "  🌤️  Weather data via AccuWeather API"
    echo "  🗄️  PostgreSQL database operations"
    echo "  📁  File system access (/tmp directory)"
    echo "  💬  Interactive chat interface"
    echo "  🔄  Real-time streaming responses"
    echo ""
    echo "REQUIREMENTS:"
    echo "  - Docker (for OpenVINO Model Server)"
    echo "  - Node.js (for MCP file system server)"
    echo "  - Python virtual environment (.venv)"
    echo ""
    exit 0
fi

# Check if virtual environment exists
if [ ! -d "$SCRIPT_DIR/.venv" ]; then
    echo "❌ Virtual environment not found at $SCRIPT_DIR/.venv"
    echo "Please create the virtual environment first using: uv venv"
    exit 1
fi

# Activate virtual environment
echo "🔧 Activating virtual environment..."
source "$SCRIPT_DIR/.venv/bin/activate"

# Check if activation was successful
if [ "$VIRTUAL_ENV" != "$SCRIPT_DIR/.venv" ]; then
    echo "❌ Failed to activate virtual environment"
    exit 1
fi

echo "✅ Virtual environment activated: $VIRTUAL_ENV"

# Check and install requirements
echo "📦 Checking and installing requirements..."
if [ -f "$SCRIPT_DIR/pyproject.toml" ]; then
    echo "🔧 Installing dependencies using uv sync..."
    uv sync
    if [ $? -ne 0 ]; then
        echo "❌ Failed to install dependencies with uv sync"
        echo "💡 Trying with pip install..."
        if [ -f "$SCRIPT_DIR/requirements.txt" ]; then
            pip install -r "$SCRIPT_DIR/requirements.txt"
        else
            echo "❌ No requirements.txt found for pip fallback"
            exit 1
        fi
    fi
elif [ -f "$SCRIPT_DIR/requirements.txt" ]; then
    echo "🔧 Installing dependencies using pip..."
    pip install -r "$SCRIPT_DIR/requirements.txt"
    if [ $? -ne 0 ]; then
        echo "❌ Failed to install requirements"
        exit 1
    fi
else
    echo "⚠️ No pyproject.toml or requirements.txt found. Proceeding without installing dependencies..."
fi

echo "✅ Dependencies check completed"

# Check and setup model
echo "🤖 Checking and setting up model..."
if [ ! -d "$SCRIPT_DIR/models" ] || [ ! -f "$SCRIPT_DIR/models/config.json" ]; then
    echo "🔧 Setting up model infrastructure..."
    
    # Download export model script
    echo "📥 Downloading model export script..."
    curl -fsSL https://raw.githubusercontent.com/openvinotoolkit/model_server/refs/heads/releases/2025/2/demos/common/export_models/export_model.py -o export_model.py
    if [ $? -ne 0 ]; then
        echo "❌ Failed to download export model script"
        exit 1
    fi
    
    # Install model export requirements
    echo "📦 Installing model export requirements..."
    uv pip install --index-strategy unsafe-best-match -r https://raw.githubusercontent.com/openvinotoolkit/model_server/refs/heads/releases/2025/2/demos/common/export_models/requirements.txt
    if [ $? -ne 0 ]; then
        echo "❌ Failed to install model export requirements"
        exit 1
    fi
    
    # Create models directory
    echo "📁 Creating models directory..."
    mkdir -p models
    
    # Export the model
    echo "🔄 Exporting Qwen3-8B model (this may take a while)..."
    "$SCRIPT_DIR/.venv/bin/python" export_model.py text_generation \
        --source_model Qwen/Qwen3-8B \
        --weight-format int8 \
        --config_file_path models/config.json \
        --model_repository_path models \
        --tools_model_type qwen3 \
        --overwrite_models \
        --enable_prefix_caching
    
    if [ $? -ne 0 ]; then
        echo "❌ Failed to export model"
        exit 1
    fi
    
    echo "✅ Model export completed"
else
    echo "✅ Model already exists, skipping setup"
fi

# Function to setup Nginx load balancer
setup_nginx_load_balancer() {
    local num_servers=$1
    echo "🔧 Setting up Nginx load balancer for $num_servers model servers..."
    
    # Create nginx configuration directory
    mkdir -p "$SCRIPT_DIR/nginx_config"
    
    # Generate nginx configuration
    cat > "$SCRIPT_DIR/nginx_config/nginx.conf" << EOF
events {
    worker_connections 4096;
}

http {
    upstream model_servers {
        least_conn;
        keepalive 32;
EOF
    
    # Add upstream servers
    for i in $(seq 0 $((num_servers-1))); do
        PORT=$((8002 + i))
        echo "        server host.docker.internal:$PORT;" >> "$SCRIPT_DIR/nginx_config/nginx.conf"
    done
    
    # Complete nginx configuration
    cat >> "$SCRIPT_DIR/nginx_config/nginx.conf" << EOF
    }
    
    # Health check configuration
    upstream health_check {
EOF
    
    # Add health check servers
    for i in $(seq 0 $((num_servers-1))); do
        PORT=$((8002 + i))
        echo "        server host.docker.internal:$PORT;" >> "$SCRIPT_DIR/nginx_config/nginx.conf"
    done
    
    cat >> "$SCRIPT_DIR/nginx_config/nginx.conf" << EOF
    }
    
    server {
        listen 8000;  # Load balancer port
        
        # Health check endpoint
        location /health {
            proxy_pass http://health_check/v1/models;
            proxy_set_header Host $host;
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_connect_timeout 2s;
            proxy_send_timeout 2s;
            proxy_read_timeout 2s;
        }
        
        # Main API endpoint
        location / {
            proxy_pass http://model_servers;
            proxy_set_header Host $host;
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header X-Forwarded-Proto $scheme;
            
            proxy_connect_timeout 10s;
            proxy_send_timeout 60s;
            proxy_read_timeout 60s;
            
            proxy_http_version 1.1;
            proxy_set_header Connection "";
            
            proxy_buffering off;
            proxy_cache off;
        }
        
        # Status endpoint
        location /nginx_status {
            stub_status on;
            access_log off;
        }
    }
    
    access_log /var/log/nginx/access.log;
    error_log /var/log/nginx/error.log;
}
EOF
    
    echo "📄 Generated Nginx configuration for $num_servers servers"
    
    # Stop existing load balancer if running
    if docker ps | grep -q "nginx_lb"; then
        echo "🛑 Stopping existing Nginx load balancer..."
        docker stop nginx_lb 2>/dev/null || true
    fi
    
    # Start Nginx load balancer
    echo "🚀 Starting Nginx load balancer on port 8000..."
    docker run -d --rm --name nginx_lb \
        --add-host=host.docker.internal:host-gateway \
        -p 8000:8000 \
        -v "$SCRIPT_DIR/nginx_config/nginx.conf:/etc/nginx/nginx.conf:ro" \
        nginx:alpine
    
    if [ $? -eq 0 ]; then
        echo "✅ Nginx load balancer started successfully"
        echo "⚖️  Load balancer available at: http://localhost:8000"
        echo "🔍 Health check endpoint: http://localhost:8000/health"
        echo "📊 Nginx status: http://localhost:8000/nginx_status"
        
        # Wait a moment and test the load balancer
        sleep 3
        echo "🧪 Testing load balancer connectivity..."
        if curl -s -f "http://localhost:8000/health" > /dev/null 2>&1; then
            echo "✅ Load balancer health check passed"
        else
            echo "⚠️  Load balancer health check failed (servers may still be initializing)"
        fi
    else
        echo "❌ Failed to start Nginx load balancer"
        return 1
    fi
}

# Check if Docker is running and start model server
echo "🐳 Checking Docker and starting model server..."
if command -v docker &> /dev/null; then
    if docker info &> /dev/null; then
        # Detect NUMA nodes
        echo "🔍 Detecting NUMA topology..."
        NUMA_NODES=$(lscpu | grep "NUMA node(s):" | awk '{print $3}')
        if [ -z "$NUMA_NODES" ] || [ "$NUMA_NODES" -eq 0 ]; then
            echo "⚠️  No NUMA nodes detected, using single instance"
            NUMA_NODES=1
        else
            echo "✅ Detected $NUMA_NODES NUMA node(s)"
        fi
        
        # Check if model servers are already running
        RUNNING_SERVERS=$(docker ps | grep "openvino/model_server.*800[2-9]" | wc -l)
        
        if [ "$RUNNING_SERVERS" -lt "$NUMA_NODES" ]; then
            # Check if all required containers are already running
            ALL_RUNNING=true
            for i in $(seq 0 $((NUMA_NODES-1))); do
                CONTAINER_NAME="ovms_qwen3_numa${i}"
                if ! docker ps | grep -q "$CONTAINER_NAME"; then
                    ALL_RUNNING=false
                    break
                fi
            done
            if $ALL_RUNNING; then
                echo "✅ All $NUMA_NODES model server containers are already running. Skipping launch."
            else
                echo "🚀 Starting $NUMA_NODES OpenVINO Model Server instance(s)..."
                # Stop any existing servers first
                if [ "$RUNNING_SERVERS" -gt 0 ]; then
                    echo "🛑 Stopping existing model servers..."
                    docker ps | grep "ovms_qwen3" | awk '{print $1}' | xargs -r docker stop
                fi
                # Start model servers for each NUMA node
                for i in $(seq 0 $((NUMA_NODES-1))); do
                    PORT=$((8002 + i))
                    CONTAINER_NAME="ovms_qwen3_numa${i}"
                    echo "🚀 Starting model server on NUMA node $i (port $PORT)..."
                    NODE_CPUS="$(lscpu | grep "NUMA node$i CPU(s):" | awk -F: '{print $2}' | tr -d ' ')"
                    THREADS=$(echo $NODE_CPUS | tr ',' '\n' | wc -l)
                    if [ "$NUMA_NODES" -gt 1 ]; then
                        docker run -d --rm --name "$CONTAINER_NAME" \
                            --cpuset-cpus="$NODE_CPUS" \
                            --network host \
                            -v "$(pwd)/models:/models:ro" \
                            openvino/model_server:2025.2.1 \
                            --rest_port "$PORT" \
                            --model_path /models/Qwen/Qwen3-8B \
                            --model_name Qwen/Qwen3-8B
                    else
                        docker run -d --rm --name "$CONTAINER_NAME" \
                            --network host \
                            -v "$(pwd)/models:/models:ro" \
                            openvino/model_server:2025.2.1 \
                            --rest_port "$PORT" \
                            --model_path /models/Qwen/Qwen3-8B \
                            --model_name Qwen/Qwen3-8B
                    fi
                    if [ $? -eq 0 ]; then
                        echo "✅ Model server started on NUMA node $i (port $PORT)"
                    else
                        echo "❌ Failed to start model server on NUMA node $i (port $PORT)"
                        # Print docker logs for the failed container (if it exists)
                        FAILED_ID=$(docker ps -a --filter "name=$CONTAINER_NAME" --format "{{.ID}}")
                        if [ -n "$FAILED_ID" ]; then
                            echo "--- Docker logs for $CONTAINER_NAME ---"
                            docker logs "$FAILED_ID" 2>&1 | tee /dev/tty
                            echo "--- Container inspect ---"
                            docker inspect "$FAILED_ID" 2>&1 | tee /dev/tty
                        else
                            echo "No container found for $CONTAINER_NAME. Check Docker image and resources."
                        fi
                        exit 1
                    fi
                done
                # Wait for servers to initialize
                echo "⏳ Waiting for model servers to initialize..."
                # Wait for each model server to respond
                for i in $(seq 0 $((NUMA_NODES-1))); do
                    PORT=$((8002 + i))
                    for attempt in {1..15}; do
                        if curl -s -f "http://localhost:$PORT/v1/config" | grep -q '"state": "AVAILABLE"'; then
                            echo "✅ Model server on port $PORT is AVAILABLE."
                            break
                        else
                            sleep 1
                        fi
                    done
                done
            fi
            
            # Verify all servers are running
            FINAL_COUNT=$(docker ps | grep "ovms_qwen3_numa" | wc -l)
            if [ "$FINAL_COUNT" -eq "$NUMA_NODES" ]; then
                echo "✅ All $NUMA_NODES model server(s) are running successfully"
                echo "🌐 Primary server available at: http://localhost:8002"
                if [ "$NUMA_NODES" -gt 1 ]; then
                    echo "🌐 Additional servers at ports: 8003-$((8001 + NUMA_NODES))"
                    
                    # Setup Nginx load balancer for multiple instances
                    echo "⚖️  Setting up Nginx load balancer..."
                    setup_nginx_load_balancer "$NUMA_NODES"
                fi
            else
                echo "❌ Some model servers failed to start properly"
                exit 1
            fi
        else
            echo "✅ Model server(s) already running ($RUNNING_SERVERS instance(s))"
            # Show running servers
            echo "📋 Running model servers:"
            docker ps | grep "ovms_qwen3" | awk '{print "   - " $NF " on port " $1}' | sed 's/.*://g' | sed 's/->.*//g'
            
            # Setup load balancer if multiple servers are running
            if [ "$RUNNING_SERVERS" -gt 1 ]; then
                echo "⚖️  Checking Nginx load balancer..."
                if ! docker ps | grep -q "nginx_lb"; then
                    setup_nginx_load_balancer "$RUNNING_SERVERS"
                else
                    echo "✅ Nginx load balancer already running"
                fi
            fi
        fi
    else
        echo "❌ Docker is installed but not running. Please start Docker service."
        exit 1
    fi
else
    echo "❌ Docker not found. Please install Docker to run the model server."
    exit 1
fi

# Check and install Node.js if needed
echo "🔍 Checking for Node.js..."
if ! command -v node &> /dev/null || ! command -v npm &> /dev/null; then
    echo "❌ Node.js not found. Installing Node.js..."
    
    # Check if we're on Ubuntu/Debian
    if command -v apt-get &> /dev/null; then
        echo "🔧 Installing Node.js via NodeSource repository..."
        curl -fsSL https://deb.nodesource.com/setup_lts.x | sudo -E bash -
        sudo apt-get install -y nodejs
    # Check if we're on CentOS/RHEL/Fedora
    elif command -v yum &> /dev/null; then
        echo "🔧 Installing Node.js via NodeSource repository..."
        curl -fsSL https://rpm.nodesource.com/setup_lts.x | sudo bash -
        sudo yum install -y nodejs
    # Check if we're on Alpine
    elif command -v apk &> /dev/null; then
        echo "🔧 Installing Node.js via apk..."
        sudo apk add --update nodejs npm
    else
        echo "❌ Unsupported package manager. Please install Node.js manually."
        echo "💡 Visit: https://nodejs.org/en/download/"
        exit 1
    fi
    
    # Verify installation
    if command -v node &> /dev/null && command -v npm &> /dev/null; then
        echo "✅ Node.js successfully installed"
        echo "📦 Node.js version: $(node --version)"
        echo "📦 npm version: $(npm --version)"
    else
        echo "❌ Failed to install Node.js"
        exit 1
    fi
else
    echo "✅ Node.js already installed"
    echo "📦 Node.js version: $(node --version)"
    echo "📦 npm version: $(npm --version)"
fi

# Check if main.py exists
if [ ! -f "$SCRIPT_DIR/main.py" ]; then
    echo "❌ main.py not found at $SCRIPT_DIR/main.py"
    exit 1
fi

# Start the application with full path to Python
echo "🚀 Starting Agentic Assistant..."


# Parse infrastructure-only flags and remove them from UI args
INFRA_ONLY_FLAGS=(--docker-numa --cleanup)
UI_ARGS=()
RUN_DOCKER_NUMA=false
RUN_CLEANUP=false
for arg in "$@"; do
    skip=false
    for infra_flag in "${INFRA_ONLY_FLAGS[@]}"; do
        if [[ "$arg" == "$infra_flag" ]]; then
            if [[ "$arg" == "--docker-numa" ]]; then
                RUN_DOCKER_NUMA=true
            fi
            if [[ "$arg" == "--cleanup" ]]; then
                RUN_CLEANUP=true
            fi
            skip=true
            break
        fi
    done
    if ! $skip; then
        UI_ARGS+=("$arg")
    fi
done

# If --cleanup is set, stop all containers and cleanup logs/volumes, then exit
if $RUN_CLEANUP; then
    echo "🧹 Stopping all model server and load balancer containers..."
    MODEL_CONTAINERS=$(docker ps --format '{{.Names}}' | grep '^ovms_qwen3_numa')
    LB_CONTAINERS=$(docker ps --format '{{.Names}}' | grep '^nginx_lb')
    if [ -n "$MODEL_CONTAINERS" ]; then
        echo "$MODEL_CONTAINERS" | xargs -r docker stop
    else
        echo "No model server containers running."
    fi
    if [ -n "$LB_CONTAINERS" ]; then
        echo "$LB_CONTAINERS" | xargs -r docker stop
    else
        echo "No load balancer containers running."
    fi
    echo "🧹 Removing nginx logs and config..."
    rm -rf "$SCRIPT_DIR/nginx_config" "$SCRIPT_DIR/models/logs" "$SCRIPT_DIR/models"/*/logs 2>/dev/null
    echo "✅ Cleanup complete."
    exit 0
fi

# If --docker-numa is set, run infrastructure setup and exit
if $RUN_DOCKER_NUMA; then
    echo "🔧 Running NUMA-aware Docker deployment and load balancer setup..."
    # This triggers the Docker/NUMA/load balancer logic above (already in script)
    # Just exit after infrastructure setup, do not start UI
    # (All setup is already performed above)
    exit 0
fi

# Determine the best base URL based on running servers

# Always use load balancer endpoint if available and multiple servers running
RUNNING_LB=$(docker ps | grep "nginx_lb" | wc -l)
RUNNING_SERVERS=$(docker ps | grep "ovms_qwen3" | wc -l)
DEFAULT_BASE_URL="http://localhost:8002/v3"
if [ "$RUNNING_LB" -gt 0 ] && [ "$RUNNING_SERVERS" -gt 1 ]; then
    DEFAULT_BASE_URL="http://localhost:8000/v3"
    echo "⚖️  Using load balancer endpoint: $DEFAULT_BASE_URL"
    echo "🔄 Load balancing across $RUNNING_SERVERS model servers"
    # Check if user explicitly set --base-url to a direct endpoint
    USER_BASE_URL=""
    for arg in "${UI_ARGS[@]}"; do
        if [[ "$arg" == "--base-url" ]]; then
            NEXT_IS_URL=true
        elif [[ "$NEXT_IS_URL" == "true" ]]; then
            USER_BASE_URL="$arg"
            break
        fi
    done
    if [[ "$USER_BASE_URL" =~ ^http://localhost:8002 ]]; then
        echo "⚠️  WARNING: Multiple model servers are running and load balancer is available. For best performance, use --base-url $DEFAULT_BASE_URL"
    fi
fi

# Check if user wants Streamlit UI

if [[ "${UI_ARGS[*]}" == *"--streamlit"* ]]; then
    echo "🌐 Starting Streamlit UI..."
    echo "🌐 Will be available at: http://127.0.0.1:8501"
    echo "💡 Use Ctrl+C to stop the server"
    echo ""
    # Remove --streamlit from arguments and add base-url if not specified
    ARGS=$(printf "%s " "${UI_ARGS[@]}" | sed 's/--streamlit//g')
    if [[ "$ARGS" != *"--base-url"* ]]; then
        ARGS="$ARGS --base-url $DEFAULT_BASE_URL"
    fi
    "$SCRIPT_DIR/.venv/bin/python" -m streamlit run "$SCRIPT_DIR/streamlit_app.py" --server.port 8501 --server.address 127.0.0.1 -- $ARGS
else
    echo "🌐 Starting Gradio UI..."
    echo "🌐 Will be available at: http://127.0.0.1:7860"
    echo "💡 Use Ctrl+C to stop the server"
    echo ""
    # Always use load balancer endpoint if available and multiple servers running
    if [ "$RUNNING_LB" -gt 0 ] && [ "$RUNNING_SERVERS" -gt 1 ]; then
        # Remove any user-supplied --base-url pointing to direct endpoint
        NEW_UI_ARGS=()
        SKIP_NEXT=false
        for ((i=0; i<${#UI_ARGS[@]}; i++)); do
            if [[ "${UI_ARGS[$i]}" == "--base-url" ]]; then
                NEXT_IS_URL=true
                if [[ "${UI_ARGS[$((i+1))]}" =~ ^http://localhost:8002 ]]; then
                    SKIP_NEXT=true
                fi
            elif [[ "$NEXT_IS_URL" == "true" ]]; then
                NEXT_IS_URL=false
                if $SKIP_NEXT; then
                    SKIP_NEXT=false
                    continue
                fi
            fi
            NEW_UI_ARGS+=("${UI_ARGS[$i]}")
        done
        UI_ARGS=("${NEW_UI_ARGS[@]}")
        # Add load balancer endpoint if not present
        if [[ "${UI_ARGS[*]}" != *"--base-url"* ]]; then
            UI_ARGS+=("--base-url" "$DEFAULT_BASE_URL")
        fi
    else
        # Add direct endpoint if not present
        if [[ "${UI_ARGS[*]}" != *"--base-url"* ]]; then
            UI_ARGS+=("--base-url" "$DEFAULT_BASE_URL")
        fi
    fi
    # Run the application with all arguments passed through
    "$SCRIPT_DIR/.venv/bin/python" "$SCRIPT_DIR/main.py" "${UI_ARGS[@]}"

    # --- Automatic Health Checks ---
    echo "\n🔎 Checking backend health..."
    # Check model server
    if curl -s -f "http://localhost:8002/v3" > /dev/null; then
        echo "✅ Model server on port 8002 is responding."
    else
        echo "❌ Model server on port 8002 is NOT responding!"
    fi

    # Check load balancer if expected
    if [ "$RUNNING_LB" -gt 0 ] && [ "$RUNNING_SERVERS" -gt 1 ]; then
        if curl -s -f "http://localhost:8000/health" > /dev/null; then
            echo "✅ Load balancer health endpoint is responding."
        else
            echo "❌ Load balancer health endpoint is NOT responding!"
        fi
    fi
fi
