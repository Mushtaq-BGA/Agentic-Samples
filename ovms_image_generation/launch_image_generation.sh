#!/bin/bash

mkdir -p models

docker run -d --rm --name ovms_image_generation --user $(id -u):$(id -g) -p 8000:8000 -v $(pwd)/models:/models/:rw \
  openvino/model_server:2025.2.1 \
    --rest_port 8000 \
    --model_repository_path /models/ \
    --task image_generation \
    --source_model OpenVINO/FLUX.1-schnell-int4-ov