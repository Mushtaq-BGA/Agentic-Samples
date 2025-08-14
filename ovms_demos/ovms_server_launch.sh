#!/bin/bash

# Docker image name
# DOCKER_IMAGE="openvino/model_server:2025.2.1"
DOCKER_IMAGE="pvelab/model_server:latest"

# Define model configurations
MODEL_NAMES=(
  "Qwen3-4B-int8-ov"
  "Phi-4-mini-instruct-int8-ov"
  "Qwen3-8B"
)
MODEL_PATHS=(
  "/models/OpenVINO/Qwen3-4B-int8-ov"
  "/models/OpenVINO/Phi-4-mini-instruct-int8-ov"
  "/models/Qwen/Qwen3-8B"
)
PORTS=(8005 8006 8007)
CPUS=("5-14" "15-24" "25-34")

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
  echo "Available models:"
  for name in "${MODEL_NAMES[@]}"; do
    echo "  $name"
  done
  exit 0
fi

# Option to stop all containers launched by this script
if [[ "$1" == "--add-model" && -n "$2" && -n "$3" ]]; then
  new_name="$2"
  new_path="$3"
  echo "Adding new model: $new_name with path: $new_path"
  MODEL_NAMES+=("$new_name")
  MODEL_PATHS+=("$new_path")
  # Assign next available port and CPU range
  next_port=$((PORTS[-1]+1))
  PORTS+=("$next_port")
  # Simple CPU assignment: next range after last
  last_cpu_range="${CPUS[-1]}"
  last_end_cpu=$(echo $last_cpu_range | cut -d'-' -f2)
  next_start_cpu=$((last_end_cpu+1))
  next_end_cpu=$((next_start_cpu+9))
  CPUS+=("$next_start_cpu-$next_end_cpu")
  echo "Assigned port $next_port and CPUs $next_start_cpu-$next_end_cpu"
  # Remove the argument so the main loop will launch all models including the new one
  shift 3
fi
if [[ "$1" == "--stop" || "$1" == "-s" ]]; then
  echo "Stopping all OVMS containers..."
  for name in "${MODEL_NAMES[@]}"; do
    container_name="ovms-${name//\//-}"
    docker stop "$container_name" 2>/dev/null && echo "Stopped $container_name" || echo "$container_name not running"
  done
  exit 0
fi

# Loop through all models and launch them
for i in "${!MODEL_NAMES[@]}"; do
  launch_model_server "${MODEL_NAMES[$i]}" "${MODEL_PATHS[$i]}" "${PORTS[$i]}" "${CPUS[$i]}"
done

# command to to pull models from Hugging Face OpenVINO space
# docker run --user $(id -u):$(id -g) \
#     -v ./models:/models:rw \
#     -e HF_TOKEN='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' \
#     --rm openvino/model_server:2025.2.1 \
#     --pull --source_model "OpenVINO/Qwen3-8B-int8-ov" \
#     --model_repository_path /models \
#     --model_name OpenVINO/Qwen3-8B-int8-ov \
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
