#!/bin/bash

docker run --cpuset-cpus $(lscpu | grep node1 | cut -d: -f2) --name ovms-server \
    -d --rm -p 8004:8004 \
    -v $(pwd)/models/ov-Llama-3.1-8B-Instruct:/model:ro \
    openvino/model_server:latest --rest_port 8004 \
    --model_name ovms-Llama-3.1-8B-Instruct \
    --model_path /model

# --log_level=DEBUG

# python export_model.py text_generation \
# --source_model meta-llama/Llama-3.1-8B-Instruct \
# --model_name ov-Llama-3.1-8B-Instruct --weight-format fp16 \
# --model_repository_path models \
# --config_file_path models/config.json
