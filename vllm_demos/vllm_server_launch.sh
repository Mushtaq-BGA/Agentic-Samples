#!/bin/bash

# List of models, ports, and threads
MODELS=(
  "meta-llama/Llama-3.1-8B-Instruct"
  "Qwen/Qwen3-4B"
  # "mistralai/Mistral-7B-Instruct-v0.2"
#  "PhysicsWallahAI/Aryabhata-1.0"  # hidden
#  "google/gemma-3-270m"  # removed
)
PORTS=(8000 8001)
THREADS=("5-19" "20-34")

# Function to launch a model container
launch_model() {
  local i="$1"
  local model_name="${MODELS[$i]}"
  local container_name="vllm-${model_name//\//-}"
  if [[ "$model_name" == "google/gemma-3-270m" ]]; then
    chat_template_arg="--chat-template /home/ubuntu/vllm_demos/gemma_chat_template.tmpl"
  else
    chat_template_arg=""
  fi
  docker run -d --net=host --entrypoint /bin/bash --name "$container_name" \
    -v ~/.cache/huggingface:/root/.cache/huggingface \
    --env "HUGGING_FACE_HUB_TOKEN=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" \
    -p ${PORTS[$i]}:${PORTS[$i]} \
    --shm-size=30g \
    --rm public.ecr.aws/q9t5s3a7/vllm-cpu-release-repo:v0.10.0 \
    -c "VLLM_RPC_TIMEOUT=100000 VLLM_ALLOW_LONG_MAX_MODEL_LEN=1 \
    VLLM_ENGINE_ITERATION_TIMEOUT_S=120 VLLM_CPU_SGL_KERNEL=1 \
    VLLM_CPU_OMP_THREADS_BIND=\"${THREADS[$i]}\" VLLM_CPU_KVCACHE_SPACE=30 \
    python3 -m vllm.entrypoints.openai.api_server \
    --model \"${MODELS[$i]}\" --port \"${PORTS[$i]}\" \
    --dtype bfloat16 --distributed-executor-backend mp \
    --block-size 128 --trust-remote-code \
    --disable-log-stats --enforce-eager \
    --max-num-batched-tokens 2048 --max-num-seqs 256 $chat_template_arg"
  echo "Launched container $container_name for model $model_name."
}

# Show help
if [[ "$1" == "--help" || "$1" == "-h" ]]; then
  echo "Usage: $0 [OPTIONS]"
  echo "Options:"
  echo "  --list, -l                 List available models"
  echo "  --stop, -s                 Stop all running vLLM containers launched by this script"
  echo "  --launch <model_name>, -n <model_name>   Launch only the specified model container"
  echo "  --launch-all, -a           Launch all model containers"
  echo "  --help, -h                 Show this help message"
  exit 0
fi

# List models
if [[ "$1" == "--list" || "$1" == "-l" ]]; then
  echo "Available models, port mappings, and CPU threads:"
  for i in "${!MODELS[@]}"; do
    echo "  ${MODELS[$i]} : Port ${PORTS[$i]} : Threads ${THREADS[$i]}"
  done
  exit 0
fi

# Stop containers
if [[ "$1" == "--stop" || "$1" == "-s" ]]; then
  echo "Stopping all vLLM containers..."
  for i in "${!MODELS[@]}"; do
    model_name="${MODELS[$i]}"
    container_name="vllm-${model_name//\//-}"
    docker stop "$container_name" 2>/dev/null && echo "Stopped $container_name" || echo "$container_name not running"
  done
  exit 0
fi

# Launch individual model
if [[ "$1" == "--launch" || "$1" == "-n" ]]; then
  target_model="$2"
  found=0
  for i in "${!MODELS[@]}"; do
    if [[ "${MODELS[$i]}" == "$target_model" ]]; then
      found=1
      launch_model "$i"
      exit 0
    fi
  done
  if [[ $found -eq 0 ]]; then
    echo "Model $target_model not found in list."
    exit 1
  fi
fi

# Launch all models
if [[ "$1" == "--launch-all" || "$1" == "-a" ]]; then
  for i in "${!MODELS[@]}"; do
    launch_model "$i"
  done
  exit 0
fi

# Prevent any further code from running
exit 0



# for i in "${!MODELS[@]}"; do
#   model_name="${MODELS[$i]}"
#   container_name="vllm-${model_name//\//-}"
#   docker run -d --net=host --entrypoint /bin/bash --name "$container_name" \
#     -v ~/.cache/huggingface:/root/.cache/huggingface \
#     --env "HUGGING_FACE_HUB_TOKEN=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" \
#     -p ${PORTS[$i]}:${PORTS[$i]} \
#     --shm-size=30g \
#     --rm public.ecr.aws/q9t5s3a7/vllm-cpu-release-repo:v0.10.0 \
#     -c "VLLM_RPC_TIMEOUT=100000 VLLM_ALLOW_LONG_MAX_MODEL_LEN=1 \
#     VLLM_ENGINE_ITERATION_TIMEOUT_S=120 VLLM_CPU_SGL_KERNEL=1 \
#     VLLM_CPU_OMP_THREADS_BIND="${THREADS[$i]}" VLLM_CPU_KVCACHE_SPACE=30 \
#     python3 -m vllm.entrypoints.openai.api_server \
#     --model "${MODELS[$i]}" --port "${PORTS[$i]}" \
#     --dtype bfloat16 --distributed-executor-backend mp \
#     --block-size 128 --trust-remote-code \
#     --disable-log-stats --enforce-eager \
#     --max-num-batched-tokens 2048 --max-num-seqs 256"
# done


# python client.py -m meta-llama/Llama-3.1-8B-Instruct -u http://localhost:8000/v1
# python client.py -m Qwen/Qwen3-4 -u http://localhost:8001/v1
