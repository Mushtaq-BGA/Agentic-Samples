#!/bin/bash
# ==============================================================================
# DL Streamer YOLO Detection Pipeline
# Robust RTSP output tested with MediaMTX + VLC
# ==============================================================================

# IE_CONFIG options
# PERFORMANCE_HINT=LATENCY - Optimize for low latency
# NUM_STREAMS=1 - Use single inference stream
# ENABLE_CPU_PINNING=YES - Pin threads to cores
# ie-config=INFERENCE_NUM_THREADS=2

# Fixed configuration
MODEL="yolo26n"
PRECISION="FP16"
INPUT="/videos/traffic.mp4"

OUTPUT=${1:-"rtsp"}

MODELS_PATH=${MODELS_PATH:-"/models"}
MODEL_PATH="${MODELS_PATH}/public/${MODEL}/${PRECISION}/${MODEL}.xml"
CPU_THREADS=2

# Validate
if [[ "${1:-}" == "-h" ]] || [[ "${1:-}" == "--help" ]]; then
    echo "Usage: $0 [OUTPUT]"
    echo "  OUTPUT: rtsp (default), fps, file"
    exit 0
fi

if [ ! -f "$MODEL_PATH" ]; then
    echo "Error: Model not found: ${MODEL_PATH}"
    exit 1
fi

echo "=== DL Streamer Pipeline ==="
echo "Model:  ${MODEL} (${PRECISION})"
echo "Input:  ${INPUT}"
echo "Output: ${OUTPUT}"

# Source
if [[ "$INPUT" == *"://"* ]]; then
    SOURCE="urisourcebin buffer-size=4096 uri=${INPUT}"
else
    SOURCE="filesrc location=${INPUT}"
fi

# Output sink
case "$OUTPUT" in
    rtsp)
        RTSP_URL="rtsp://127.0.0.1:8554/yolo_output"
        echo ">>> RTSP: ${RTSP_URL}"
        
        # Robust RTSP pipeline:
        # - videorate: ensure consistent framerate for encoder
        # - video/x-raw caps: explicit format negotiation
        # - x264enc with zerolatency + frequent keyframes
        # - bitrate 6000 for good quality at 720p
        PIPELINE="gst-launch-1.0 -e \
            ${SOURCE} ! decodebin3 ! \
            queue max-size-buffers=10 max-size-time=0 max-size-bytes=0 ! \
            gvadetect model=${MODEL_PATH} device=CPU pre-process-backend=opencv ! \
            queue max-size-buffers=10 max-size-time=0 max-size-bytes=0 ! \
            gvawatermark ! \
            videoconvert ! \
            videorate ! video/x-raw,framerate=30/1 ! \
            x264enc threads=2 bitrate=6000 speed-preset=ultrafast tune=zerolatency key-int-max=15 ! \
            video/x-h264,profile=baseline ! \
            rtspclientsink location=${RTSP_URL} protocols=tcp"
        echo ""
        echo "Pipeline: ${PIPELINE}"
        echo ""
        exec ${PIPELINE}
        ;;
    fps)
        PIPELINE="gst-launch-1.0 \
            ${SOURCE} ! decodebin3 ! \
            queue ! \
            gvadetect model=${MODEL_PATH} device=CPU pre-process-backend=opencv ! \
            gvafpscounter ! fakesink async=false"
        echo ""
        echo "Pipeline: ${PIPELINE}"
        echo ""
        exec ${PIPELINE}
        ;;
    file)
        OUTPUT_FILE="/workspace/output.mp4"
        rm -f "$OUTPUT_FILE"
        echo ">>> File: ${OUTPUT_FILE}"
        PIPELINE="gst-launch-1.0 -e \
            ${SOURCE} ! decodebin3 ! \
            queue ! \
            gvadetect model=${MODEL_PATH} device=CPU pre-process-backend=opencv ! \
            queue ! \
            gvawatermark ! videoconvert ! \
            x264enc speed-preset=ultrafast ! h264parse ! \
            mp4mux ! filesink location=${OUTPUT_FILE}"
        echo ""
        echo "Pipeline: ${PIPELINE}"
        echo ""
        exec ${PIPELINE}
        ;;
    *)
        echo "Error: Invalid output: $OUTPUT (use: rtsp, fps, file)"
        exit 1
        ;;
esac
