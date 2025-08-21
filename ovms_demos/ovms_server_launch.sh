#!/bin/bash

# Docker image name
DOCKER_IMAGE="openvino/model_server:2025.2.1"
# DOCKER_IMAGE="pvelab/model_server:latest"

# Define model configurations
# MODEL_NAMES=(
#   "Qwen3-4B-int8-ov"
#   "Phi-4-mini-instruct-int8-ov"
#   "Qwen3-8B"
# )
# MODEL_PATHS=(
#   "/models/OpenVINO/Qwen3-4B-int8-ov"
#   "/models/OpenVINO/Phi-4-mini-instruct-int8-ov"
#   "/models/Qwen/Qwen3-8B"
# )

MODEL_NAMES=(
  "FLUX.1-schnell-int4-ov"
  # "Phi-3.5-vision-instruct-int8-ov"
  "Qwen2.5-VL-7B-Instruct-int8"
  "llava-v1.6-mistral-7b-int8"
)
MODEL_PATHS=(
  "models/OpenVINO/FLUX.1-schnell-int4-ov"
  # "models/OpenVINO/Phi-3.5-vision-instruct-int8-ov"
  "models/Qwen2.5-VL-7B-Instruct-int8"
  "models/llava-v1.6-mistral-7b-int8"
)
PORTS=(8010 8011 8012)
CPUS=("35-54" "55-74" "75-94")

# Function to launch a model server
launch_model_server() {
  local name="$1"
  local path="$2"
  local port="$3"
  local cpus="$4"
  local container_name="ovms-${name//\//-}"

  echo "Launching $name on port $port with CPUs $cpus..."
  docker run -d --cpuset-cpus "$cpus" --name "$container_name" \
    --rm -p "$port":"$port" \
    -v "$(pwd)/models:/models:ro" \
    "$DOCKER_IMAGE" \
    --rest_port "$port" \
    --model_name "$name" \
    --model_path "$path" \
    --log_level DEBUG
}

# Option to list model names
if [[ "$1" == "--list" || "$1" == "-l" ]]; then
  echo "Available models, port mappings, and CPU assignments:"
  for i in "${!MODEL_NAMES[@]}"; do
    echo "  ${MODEL_NAMES[$i]} : Port ${PORTS[$i]} : CPUs ${CPUS[$i]}"
  done
  exit 0
fi

# Option to stop all containers launched by this script
if [[ "$1" == "--stop" || "$1" == "-s" ]]; then
  echo "Stopping all OVMS containers..."
  for name in "${MODEL_NAMES[@]}"; do
    container_name="ovms-${name//\//-}"
    docker stop "$container_name" 2>/dev/null && echo "Stopped $container_name" || echo "$container_name not running"
  done
  exit 0
fi

# Show help
if [[ "$1" == "--help" || "$1" == "-h" ]]; then
  echo "Usage: $0 [OPTIONS]"
  echo "Options:"
  echo "  --list, -l                 List available models"
  echo "  --launch, -a               Launch all models"
  echo "  --name <model_name>, -n <model_name>  Launch a specific model by name"
  echo "  --stop, -s                 Stop all running OVMS containers launched by this script"
  echo "  --help, -h                 Show this help message"
  exit 0
fi

# Option to launch all models
if [[ "$1" == "--launch" || "$1" == "-a" ]]; then
  for i in "${!MODEL_NAMES[@]}"; do
    launch_model_server "${MODEL_NAMES[$i]}" "${MODEL_PATHS[$i]}" "${PORTS[$i]}" "${CPUS[$i]}"
  done
  exit 0
fi

# Option to launch a specific model by name
if [[ "$1" == "--name" || "$1" == "-n" ]]; then
  target_name="$2"
  found=0
  for i in "${!MODEL_NAMES[@]}"; do
    if [[ "${MODEL_NAMES[$i]}" == "$target_name" ]]; then
      found=1
      launch_model_server "${MODEL_NAMES[$i]}" "${MODEL_PATHS[$i]}" "${PORTS[$i]}" "${CPUS[$i]}"
      exit 0
    fi
  done
  if [[ $found -eq 0 ]]; then
    echo "Model $target_name not found in list."
    exit 1
  fi
fi


# command to to pull models from Hugging Face OpenVINO space
# docker run --user $(id -u):$(id -g) \
#     -v ./models:/models:rw \
#     -e HF_TOKEN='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' \
#     --rm openvino/model_server:2025.2.1 \
#     --pull --source_model "OpenVINO/Phi-3.5-vision-instruct-int8-ov" \
#     --model_repository_path /models \
#     --model_name OpenVINO/Phi-3.5-vision-instruct-int8-ov \
#     --task text_generation

# docker run --cpuset-cpus 5-14 --name ovms-qwen \
#     --rm -p 8005:8005 \
#     -v $(pwd)/models:/models:ro \
#     --rm openvino/model_server:2025.2.1 \
#     --rest_port 8005 \
#     --model_name Qwen/Qwen3-8B \
#     --model_path /models/Qwen/Qwen3-8B

# docker run --cpuset-cpus 15-24 --name ovms-phi \
#     --rm -p 8006:8006 \
#     -v $(pwd)/models:/models:ro \
#     --rm openvino/model_server:2025.2.1 \
#     --rest_port 8006 \
#     --model_name Phi-4-mini-instruct-int8-ov \
#     --model_path /models/OpenVINO/Phi-4-mini-instruct-int8-ov


# uv run client.py --model Qwen3-4B-int8-ov --base-url http://localhost:8003/v3

          # reasoning_parser: "qwen3",
          # enable_tool_guided_generation:  true,
