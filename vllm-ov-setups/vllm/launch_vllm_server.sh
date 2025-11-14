#!/bin/bash

docker run -it -d --rm --entrypoint /bin/bash -v /data/huggingface:/root/.cache/huggingface \
    -v /data:/data -e HF_TOKEN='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' --net=host --shm-size=4g \
    -e VLLM_CPU_KVCACHE_SPACE=40 \
    --name vllm-cpu public.ecr.aws/q9t5s3a7/vllm-cpu-release-repo:v0.10.1 \
    -c "python3 -m vllm.entrypoints.openai.api_server \
    --model meta-llama/Llama-3.1-8B-Instruct --dtype bfloat16 \
    --served_model_name=vllm-Llama-3.1-8B-Instruct \
    --distributed-executor-backend mp --block-size 128 --trust-remote-code \
    --enable-chunked-prefill --disable-log-stats --enforce-eager \
    --max-num-batched-tokens 512 --max-num-seqs 256"

    # -e VLLM_RPC_TIMEOUT=100000 -e VLLM_ALLOW_LONG_MAX_MODEL_LEN=1 -e VLLM_ENGINE_ITERATION_TIMEOUT_S=120 \
    # -e VLLM_CPU_SGL_KERNEL=1 
