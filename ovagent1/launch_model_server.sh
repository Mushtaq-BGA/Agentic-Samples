#!/bin/bash


# ===================================container for ovagent1.py models========================================


# This script launches a Docker container for the Llama model
docker run -d --rm -p 8000:8000 --name ovms-llama \
    -v $(pwd)/models:/models:ro openvino/model_server:2025.2.1 \
    --rest_port 8000 --model_path /models/meta-llama/Llama-3.1-8B-Instruct \
    --model_name Llama-3.1-8B-Instruct


# This script launches a Docker container for the Hermes model
docker run -d --rm -p 8001:8001 --name ovms-hermes \
    -v $(pwd)/models:/models:ro openvino/model_server:2025.2.1 \
    --rest_port 8001 --model_path /models/NousResearch/Hermes-3-Llama-3.1-8B \
    --model_name Hermes-3-Llama-3.1-8B


# This script launches a Docker container for the Qwen model
docker run -d --rm -p 8002:8002 --name ovms-qwen \
    -v $(pwd)/models:/models:ro openvino/model_server:2025.2.1 \
    --rest_port 8002 --model_path /models/Qwen/Qwen3-4B \
    --model_name Qwen/Qwen3-4B


# This script launches a Docker container for the Phi4 model
docker run -d --rm -p 8003:8003 --name ovms-phi4 \
    -v $(pwd)/models:/models:ro openvino/model_server:2025.2.1 \
    --rest_port 8003 --model_path /models/microsoft/Phi-4-mini-instruct \
    --model_name Phi-4-mini-instruct