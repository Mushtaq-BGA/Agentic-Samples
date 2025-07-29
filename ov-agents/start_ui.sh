#!/bin/bash


# --- CONFIG & ENV ---
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export ACCUWEATHER_API_KEY='w9I2q1u7O3SAh0SmuH1xG7frTj1ACAtc'
cd "$SCRIPT_DIR"

# --- HELP ---
if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    cat <<EOF
🤖 Agentic Assistant UI Startup Script
======================================
Usage: $0 [OPTIONS]
  -h, --help          Show this help message
  --no-ui             Run in command line mode instead of Gradio UI
  --query TEXT        Query to pass to the agent (only used with --no-ui)
  --model TEXT        Model name to use (default: Qwen/Qwen3-8B)
  --base-url TEXT     Base URL for the OpenAI API
  --stream            Stream output from the agent
  --enable-mcp        Enable all MCP server connections (default: skipped)
  --enable-weather-mcp    Enable Weather MCP server only
  --enable-fs-mcp        Enable Filesystem MCP server only
  --enable-postgres-mcp  Enable PostgreSQL MCP server only
  --test-mode         Test mode - don't make actual API calls
  --verbose           Show detailed logging and debug information
  --docker-numa       Setup NUMA-aware Docker deployment and load balancer, do not start UI
  --cleanup           Stop all model server and load balancer containers, kill weather MCP npx
EOF
    exit 0
fi



# --- CLEANUP ---
if [[ "$@" == *"--cleanup"* ]]; then
    echo "🧹 Stopping model server and load balancer containers..."
    docker ps --format '{{.Names}}' | grep '^ovms_qwen3_numa' | xargs -r docker stop
    docker ps --format '{{.Names}}' | grep '^nginx_lb' | xargs -r docker stop
    echo "✅ Cleanup complete."
    exit 0
fi

# --- PYTHON ENV ---
if [ ! -d "$SCRIPT_DIR/.venv" ]; then
    echo "❌ Virtual environment not found. Please create it with: uv venv"
    exit 1
fi
source "$SCRIPT_DIR/.venv/bin/activate"
if [ "$VIRTUAL_ENV" != "$SCRIPT_DIR/.venv" ]; then
    echo "❌ Failed to activate virtual environment"
    exit 1
fi
echo "✅ Python venv activated"
if [ -f "$SCRIPT_DIR/pyproject.toml" ]; then
    uv sync || pip install -r "$SCRIPT_DIR/requirements.txt"
elif [ -f "$SCRIPT_DIR/requirements.txt" ]; then
    pip install -r "$SCRIPT_DIR/requirements.txt"
fi
echo "✅ Dependencies ready"


# --- MODEL SETUP ---
if [ ! -d "$SCRIPT_DIR/models" ] || [ ! -f "$SCRIPT_DIR/models/config.json" ]; then
    echo "🔧 Setting up model..."
    curl -fsSL https://raw.githubusercontent.com/openvinotoolkit/model_server/refs/heads/releases/2025/2/demos/common/export_models/export_model.py -o export_model.py || exit 1
    uv pip install --index-strategy unsafe-best-match -r https://raw.githubusercontent.com/openvinotoolkit/model_server/refs/heads/releases/2025/2/demos/common/export_models/requirements.txt || exit 1
    mkdir -p models
    "$SCRIPT_DIR/.venv/bin/python" export_model.py text_generation \
        --source_model Qwen/Qwen3-8B \
        --weight-format int8 \
        --config_file_path models/config.json \
        --model_repository_path models \
        --tools_model_type qwen3 \
        --overwrite_models \
        --enable_prefix_caching || exit 1
    echo "✅ Model exported"
else
    echo "✅ Model already exists"
fi



# --- FUNCTIONS ---
setup_nginx_load_balancer() {
    local num_servers="$1"
    local conf_file="$SCRIPT_DIR/nginx_config/nginx.conf"
    mkdir -p "$SCRIPT_DIR/nginx_config"
    printf "worker_processes auto;\n" > "${conf_file}"
    printf "worker_rlimit_nofile 65535;\n" >> "${conf_file}"
    printf "events {\n    worker_connections 65535;\n    multi_accept on;\n}\n" >> "${conf_file}"
    printf "http {\n    upstream model_servers {\n        least_conn;\n        keepalive 32;\n" >> "${conf_file}"
    for i in $(seq 0 $((num_servers-1))); do
        PORT=$((8002 + i))
        printf "        server 127.0.0.1:%s max_fails=3 fail_timeout=10s;\n" "$PORT" >> "${conf_file}"
    done
    printf "    }\n    server {\n        listen 8000;\n        location / {\n            proxy_pass http://model_servers;\n            proxy_set_header Host \$host;\n            proxy_set_header X-Real-IP \$remote_addr;\n            proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;\n            proxy_set_header X-Forwarded-Proto \$scheme;\n            proxy_http_version 1.1;\n            proxy_set_header Connection \"\";\n            proxy_connect_timeout 300s;\n            proxy_send_timeout 300s;\n            proxy_read_timeout 300s;\n            send_timeout 300s;\n            proxy_buffering off;\n            tcp_nopush on;\n            tcp_nodelay on;\n            client_max_body_size 128m;\n            proxy_buffers 16 512k;\n            proxy_busy_buffers_size 512k;\n            proxy_temp_file_write_size 512k;\n        }\n    }\n}\n" >> "${conf_file}"
    echo "✅ Nginx config generated at $conf_file"
    # Start Nginx container
    docker rm -f nginx_lb &>/dev/null
    docker run -d --rm --name nginx_lb --network host -v "$conf_file:/etc/nginx/nginx.conf:ro" nginx:stable
    sleep 2
    if docker ps | grep -q nginx_lb; then
        echo "✅ Nginx load balancer container is running."
    else
        echo "❌ Nginx load balancer failed to start. Check logs with: docker logs nginx_lb"
    fi
}


# --- NODE.JS ---
if ! command -v node &> /dev/null || ! command -v npm &> /dev/null; then
    if command -v apt-get &> /dev/null; then
        curl -fsSL https://deb.nodesource.com/setup_lts.x | sudo -E bash - && sudo apt-get install -y nodejs
    elif command -v yum &> /dev/null; then
        curl -fsSL https://rpm.nodesource.com/setup_lts.x | sudo bash - && sudo yum install -y nodejs
    elif command -v apk &> /dev/null; then
        sudo apk add --update nodejs npm
    else
        echo "❌ Please install Node.js manually."
        exit 1
    fi
fi


# --- MAIN APP ---
if [ ! -f "$SCRIPT_DIR/main.py" ]; then
    echo "❌ main.py not found."
    exit 1
fi
RUN_DOCKER_NUMA=true
RUN_CLEANUP=false
ENABLE_MCP=false
ENABLE_WEATHER_MCP=false
ENABLE_FS_MCP=false
ENABLE_POSTGRES_MCP=false
for arg in "$@"; do
    case "$arg" in
        --docker-numa) ;; # Option is now default, ignore if passed
        --cleanup) RUN_CLEANUP=true ;;
        --enable-mcp) ENABLE_MCP=true ; UI_ARGS+=("$arg") ;;
        --enable-weather-mcp) ENABLE_WEATHER_MCP=true ; UI_ARGS+=("$arg") ;;
        --enable-fs-mcp) ENABLE_FS_MCP=true ; UI_ARGS+=("$arg") ;;
        --enable-postgres-mcp) ENABLE_POSTGRES_MCP=true ; UI_ARGS+=("$arg") ;;
        *) UI_ARGS+=("$arg") ;;
    esac
done


# --- CLEANUP ---
if $RUN_CLEANUP; then
    echo "🧹 Stopping model server and load balancer containers..."
    docker ps --format '{{.Names}}' | grep '^ovms_qwen3_numa' | xargs -r docker stop
    docker ps --format '{{.Names}}' | grep '^nginx_lb' | xargs -r docker stop
    echo "✅ Cleanup complete."
    exit 0
fi


# --- INFRA ONLY ---
if $RUN_DOCKER_NUMA; then
    NUMA_NODES=$(lscpu | grep "NUMA node(s):" | awk '{print $3}')
    [ -z "$NUMA_NODES" ] || [ "$NUMA_NODES" -eq 0 ] && NUMA_NODES=1
    RUNNING_SERVERS=$(docker ps | grep "openvino/model_server.*800[2-9]" | wc -l)
    if [ "$RUNNING_SERVERS" -lt "$NUMA_NODES" ]; then
        for i in $(seq 0 $((NUMA_NODES-1))); do
            PORT=$((8002 + i))
            CONTAINER_NAME="ovms_qwen3_numa${i}"
            NODE_CPUS="$(lscpu | grep "NUMA node$i CPU(s):" | awk -F: '{print $2}' | tr -d ' ')"
            if ! docker ps | grep -q "$CONTAINER_NAME"; then
                docker run -d --rm --name "$CONTAINER_NAME" \
                    ${NODE_CPUS:+--cpuset-cpus="$NODE_CPUS"} \
                    --network host \
                    --ulimit nofile=65535:65535 \
                    -v "$(pwd)/models:/models:ro" \
                    openvino/model_server:2025.2.1 \
                    --rest_port "$PORT" \
                    --model_path /models/Qwen/Qwen3-8B \
                    --model_name Qwen/Qwen3-8B \
                    --rest_workers 200
            fi
        done
        # Wait for servers to initialize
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
    FINAL_COUNT=$(docker ps | grep "ovms_qwen3_numa" | wc -l)
    if [ "$FINAL_COUNT" -eq "$NUMA_NODES" ]; then
        echo "✅ All $NUMA_NODES model server(s) running"
        [ "$NUMA_NODES" -gt 1 ] && setup_nginx_load_balancer "$NUMA_NODES"
    else
        echo "❌ Some model servers failed to start"
        exit 1
    fi
    echo "🔧 NUMA-aware Docker deployment and load balancer setup done."
    # Continue to UI launch after infra setup
fi


# --- BASE URL LOGIC ---
RUNNING_LB=$(docker ps | grep "haproxy_lb" | wc -l)
RUNNING_SERVERS=$(docker ps | grep "ovms_qwen3" | wc -l)
DEFAULT_BASE_URL="http://localhost:8000/v3"
if [ "$RUNNING_LB" -gt 0 ] && [ "$RUNNING_SERVERS" -gt 1 ]; then
    echo "⚖️  Using load balancer endpoint: $DEFAULT_BASE_URL"
fi


# --- UI LAUNCH ---
if [[ "${UI_ARGS[*]}" == *"--streamlit"* ]]; then
    # --- MCP Server Management ---
    # PostgreSQL MCP
    if $ENABLE_MCP || $ENABLE_POSTGRES_MCP; then
        if ! command -v psql &> /dev/null; then echo "❌ psql not found"; exit 1; fi
        PG_CONN_STRING="postgresql://postgres:postgres123@127.0.0.1:5432/postgres"
        psql "$PG_CONN_STRING" -c '\q' &>/dev/null || { echo "❌ Unable to connect to PostgreSQL"; exit 1; }
        "$SCRIPT_DIR/start_postgres_server.sh" & sleep 2
    fi
    # --- Argument Filtering ---
    ARGS=()
    MCP_FLAG_SET=()
    for arg in "${UI_ARGS[@]}"; do
        [[ "$arg" == "--streamlit" ]] && continue
        case "$arg" in
            --enable-mcp|--enable-weather-mcp|--enable-fs-mcp|--enable-postgres-mcp)
                [[ ! " ${MCP_FLAG_SET[*]} " =~ " $arg " ]] && MCP_FLAG_SET+=("$arg") && ARGS+=("$arg")
                ;;
            *) ARGS+=("$arg") ;;
        esac
    done
    [[ ! "${ARGS[*]}" =~ "--base-url" ]] && ARGS+=("--base-url" "$DEFAULT_BASE_URL")
    $ENABLE_MCP && [[ ! "${ARGS[*]}" =~ "--enable-mcp" ]] && ARGS+=("--enable-mcp")
    # $ENABLE_WEATHER_MCP && [[ ! "${ARGS[*]}" =~ "--enable-weather-mcp" ]] && ARGS+=("--enable-weather-mcp")
    $ENABLE_FS_MCP && [[ ! "${ARGS[*]}" =~ "--enable-fs-mcp" ]] && ARGS+=("--enable-fs-mcp")
    $ENABLE_POSTGRES_MCP && [[ ! "${ARGS[*]}" =~ "--enable-postgres-mcp" ]] && ARGS+=("--enable-postgres-mcp")
    if ! $ENABLE_MCP && ! $ENABLE_FS_MCP && ! $ENABLE_POSTGRES_MCP; then ARGS+=("--skip-mcp"); fi
    # If no MCP enabled, skip MCP
    # --- Health Checks ---
    echo "\n🔎 Backend diagnostics before launching Streamlit UI:"
    echo "Checking model server status (http://localhost:8002/v1/config)..."
    MODEL_STATUS=$(curl -s -f "http://localhost:8002/v1/config")
    if echo "$MODEL_STATUS" | grep -q '"state": "AVAILABLE"'; then
        echo "✅ Model server reports model AVAILABLE."
    else
        echo "❌ Model server is NOT AVAILABLE!"
        echo "--- Model server /v1/config response ---"
        echo "$MODEL_STATUS"
    fi
    if [ "$RUNNING_LB" -gt 0 ] && [ "$RUNNING_SERVERS" -gt 1 ]; then
        echo "Checking load balancer (http://localhost:8000/v1/config)..."
        curl -s -f "http://localhost:8000/v1/config" > /dev/null && echo "✅ Load balancer health endpoint is responding." || {
            echo "❌ Load balancer health endpoint is NOT responding!";
        }
    fi
    # --- Launch UI ---
    echo "Running: $SCRIPT_DIR/.venv/bin/python -m streamlit run $SCRIPT_DIR/streamlit_app.py --server.port 8501 --server.address 127.0.0.1 -- ${ARGS[*]}"
    "$SCRIPT_DIR/.venv/bin/python" -m streamlit run "$SCRIPT_DIR/streamlit_app.py" --server.port 8501 --server.address 127.0.0.1 -- "${ARGS[@]}"
else
    # --- Argument Filtering ---
    # Only pass supported flags to main.py
    [[ ! "${UI_ARGS[*]}" =~ "--base-url" ]] && UI_ARGS+=("--base-url" "$DEFAULT_BASE_URL")
    NEW_UI_ARGS=()
    for arg in "${UI_ARGS[@]}"; do
        case "$arg" in
            --enable-mcp) NEW_UI_ARGS+=("$arg") ;;
            --enable-weather-mcp) : ;; # skip unsupported flag
            --enable-fs-mcp|--enable-postgres-mcp) : ;;
            *) NEW_UI_ARGS+=("$arg") ;;
        esac
    done
    UI_ARGS=("${NEW_UI_ARGS[@]}")
    $ENABLE_MCP && [[ ! "${UI_ARGS[*]}" =~ "--enable-mcp" ]] && UI_ARGS+=("--enable-mcp")
    # --- Health Checks ---
    echo "\n🔎 Backend diagnostics before launching Gradio UI:"
    echo "Checking model server status (http://localhost:8002/v1/config)..."
    MODEL_STATUS=$(curl -s -f "http://localhost:8002/v1/config")
    if echo "$MODEL_STATUS" | grep -q '"state": "AVAILABLE"'; then
        echo "✅ Model server reports model AVAILABLE."
    else
        echo "❌ Model server is NOT AVAILABLE!"
        echo "--- Model server /v1/config response ---"
        echo "$MODEL_STATUS"
    fi
    if [ "$RUNNING_LB" -gt 0 ] && [ "$RUNNING_SERVERS" -gt 1 ]; then
        echo "Checking load balancer (http://localhost:8000/health)..."
        curl -s -f "http://localhost:8000/health" > /dev/null && echo "✅ Load balancer health endpoint is responding." || {
            echo "❌ Load balancer health endpoint is NOT responding!";
        }
    fi
    # --- Launch Backend ---
    echo "Running: $SCRIPT_DIR/.venv/bin/python $SCRIPT_DIR/main.py ${UI_ARGS[*]}"
    "$SCRIPT_DIR/.venv/bin/python" "$SCRIPT_DIR/main.py" "${UI_ARGS[@]}"
fi