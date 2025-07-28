# OpenVINO Model Server (OVMS) Image Generation Demo

This folder contains a Gradio-based web interface for AI image generation using OpenVINO FLUX.1-schnell model.

## Features

🎨 **Beautiful Gradio UI** - Modern, user-friendly web interface  
🚀 **Compact Layout** - All controls fit on screen without scrolling  
🎛️ **Interactive Controls** - Adjust seed, steps, width, height in real-time  
💡 **Example Prompts** - Quick-click buttons for inspiration  
📊 **Real-time Status** - Shows generation progress and results  
💾 **Auto-save** - Images automatically saved with timestamps  

## Files

- `client.py` - Main Gradio application with enhanced UI
- `launch_image_generation.sh` - Script to launch the image generation server
- `.gitignore` - Git ignore rules for models and generated images

## Usage

1. Start the OpenVINO Model Server (OVMS) with FLUX model
2. Run the Gradio interface: `python client.py`
3. Open browser to `http://localhost:7860`
4. Enter prompts and generate beautiful AI images!

## Requirements

- gradio
- openai
- pillow
- OpenVINO Model Server running on localhost:8000

## Model

Uses OpenVINO/FLUX.1-schnell-int4-ov model for fast, high-quality image generation.
