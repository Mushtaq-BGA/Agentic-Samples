"""
MCP Server for Object Detection using YOLOv8 and RT-DETR
Detects objects in images and returns class names
"""

import cv2
import numpy as np
import supervision as sv
from ultralytics import YOLO, RTDETR
from fastmcp import FastMCP
import urllib.request
from urllib.parse import urlparse

# Initialize FastMCP server
mcp = FastMCP("Object Detection Server")

# Load models globally
yolo_model = YOLO('yolov8s.pt')
rtdetr_model = RTDETR('rtdetr-l.pt')

# Model registry
MODELS = {
    'yolov8': yolo_model,
    'rtdetr': rtdetr_model
}


@mcp.tool()
def detect_objects(image_path: str, model_name: str = "yolov8") -> dict:
    """
    Detect objects in an image and return their class names.
    
    Args:
        image_path: Path to the source image file or URL to an image
        model_name: Model to use for detection. Options: 'yolov8' (default) or 'rtdetr'
        
    Returns:
        Dictionary containing detected object class names, confidence scores, and count
    """
    try:
        # Validate model name
        if model_name not in MODELS:
            return {
                "error": f"Invalid model name: {model_name}. Available models: {list(MODELS.keys())}",
                "detections": []
            }
        
        # Get the selected model
        model = MODELS[model_name]
        
        # Check if image_path is a URL or local file
        parsed_url = urlparse(image_path)
        is_url = parsed_url.scheme in ('http', 'https')
        
        if is_url:
            # Download image from URL
            try:
                req = urllib.request.Request(
                    image_path,
                    headers={'User-Agent': 'Mozilla/5.0'}
                )
                with urllib.request.urlopen(req) as response:
                    image_array = np.asarray(bytearray(response.read()), dtype=np.uint8)
                    image = cv2.imdecode(image_array, cv2.IMREAD_COLOR)
            except Exception as e:
                return {
                    "error": f"Failed to download image from URL: {image_path}. Error: {str(e)}",
                    "detections": []
                }
        else:
            # Read local image file
            image = cv2.imread(image_path)
        
        if image is None:
            return {
                "error": f"Failed to load image from path: {image_path}",
                "detections": []
            }
        
        # Run detection
        result = model(image)[0]
        detections = sv.Detections.from_ultralytics(result)
        
        # Get class names
        class_names = [
            model.model.names[class_id]
            for class_id in detections.class_id
        ]
        
        # Prepare detailed results
        detected_objects = []
        for i, (class_name, confidence, bbox) in enumerate(
            zip(class_names, detections.confidence, detections.xyxy)
        ):
            detected_objects.append({
                "id": i + 1,
                "class": class_name,
                "confidence": float(confidence),
                "bbox": {
                    "x1": float(bbox[0]),
                    "y1": float(bbox[1]),
                    "x2": float(bbox[2]),
                    "y2": float(bbox[3])
                }
            })
        
        return {
            "success": True,
            "model_used": model_name,
            "image_path": image_path,
            "total_detections": len(class_names),
            "unique_classes": list(set(class_names)),
            "detections": detected_objects,
            "class_names": class_names
        }
        
    except Exception as e:
        return {
            "error": f"Error during detection: {str(e)}",
            "detections": []
        }


@mcp.tool()
def get_available_classes(model_name: str = "yolov8") -> dict:
    """
    Get all available class names that a model can detect.
    
    Args:
        model_name: Model to query. Options: 'yolov8' (default) or 'rtdetr'
    
    Returns:
        Dictionary containing all class names supported by the model
    """
    if model_name not in MODELS:
        return {
            "error": f"Invalid model name: {model_name}. Available models: {list(MODELS.keys())}"
        }
    
    model = MODELS[model_name]
    return {
        "model": model_name,
        "total_classes": len(model.model.names),
        "classes": model.model.names
    }


@mcp.tool()
def list_available_models() -> dict:
    """
    List all available detection models.
    
    Returns:
        Dictionary containing available models and their descriptions
    """
    return {
        "available_models": list(MODELS.keys()),
        "models": {
            "yolov8": {
                "name": "YOLOv8s",
                "description": "YOLOv8 Small - Fast and efficient object detection",
                "file": "yolov8s.pt"
            },
            "rtdetr": {
                "name": "RT-DETR-L",
                "description": "Real-Time Detection Transformer Large - High accuracy transformer-based detection",
                "file": "rtdetr-l.pt"
            }
        }
    }


if __name__ == "__main__":
    # Run the MCP server
    mcp.run()
