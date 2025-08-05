#!/bin/bash


# ===================================container for ovagent1.py models========================================

MODELS=(llama qwen phi4)

function launch_llama() {
    docker run -d --rm -p 8000:8000 --name ovms-llama \
        -v $(pwd)/models:/models:ro openvino/model_server:2025.2.1 \
        --rest_port 8000 --model_path /models/meta-llama/Llama-3.1-8B-Instruct \
        --model_name Llama-3.1-8B-Instruct
}

function launch_qwen() {
    docker run -d --rm -p 8002:8002 --name ovms-qwen \
        -v $(pwd)/models:/models:ro openvino/model_server:2025.2.1 \
        --rest_port 8002 --model_path /models/Qwen/Qwen3-4B \
        --model_name Qwen/Qwen3-4B
}

function launch_phi4() {
    docker run -d --rm -p 8003:8003 --name ovms-phi4 \
        -v $(pwd)/models:/models:ro openvino/model_server:2025.2.1 \
        --rest_port 8003 --model_path /models/microsoft/Phi-4-mini-instruct \
        --model_name Phi-4-mini-instruct
}

function stop_llama() {
    docker stop ovms-llama
}

function stop_qwen() {
    docker stop ovms-qwen
}

function stop_phi4() {
    docker stop ovms-phi4
}

function launch_all() {
    launch_llama
    launch_qwen
    launch_phi4
}

function stop_all() {
    stop_llama
    stop_qwen
    stop_phi4
}

function show_ports() {
    echo "Model Port Mapping:"
    echo "llama : 8000"
    echo "qwen  : 8002"
    echo "phi4  : 8003"
}

case "$1" in
    llama)
        launch_llama
        ;;
    qwen)
        launch_qwen
        ;;
    phi4)
        launch_phi4
        ;;
    all)
        launch_all
        ;;
    stop-llama)
        stop_llama
        ;;
    stop-qwen)
        stop_qwen
        ;;
    stop-phi4)
        stop_phi4
        ;;
    stop-all)
        stop_all
        ;;
    ports)
        show_ports
        ;;
    *)
        echo "Usage: $0 {llama|qwen|phi4|all|stop-llama|stop-qwen|stop-phi4|stop-all|ports}"
        exit 1
        ;;
esac