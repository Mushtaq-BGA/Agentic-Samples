"""
Interactive test UI for Object Detection MCP Server
Test the server functions directly without needing the full MCP client
"""

import cv2
import supervision as sv
from ultralytics import YOLO, RTDETR
import os

# Load models
print("Loading models...")
yolo_model = YOLO('yolov8s.pt')
rtdetr_model = RTDETR('rtdetr-l.pt')

MODELS = {
    'yolov8': yolo_model,
    'rtdetr': rtdetr_model
}

print("✅ Models loaded!\n")


def list_available_models():
    """List all available detection models"""
    return {
        "available_models": list(MODELS.keys()),
        "models": {
            "yolov8": {
                "name": "YOLOv8s",
                "description": "Fast and efficient object detection",
                "file": "yolov8s.pt"
            },
            "rtdetr": {
                "name": "RT-DETR-L",
                "description": "High accuracy transformer-based detection",
                "file": "rtdetr-l.pt"
            }
        }
    }


def get_available_classes(model_name="yolov8"):
    """Get all available class names that a model can detect"""
    if model_name not in MODELS:
        return {
            "error": f"Invalid model name: {model_name}. Available: {list(MODELS.keys())}"
        }
    
    model = MODELS[model_name]
    return {
        "model": model_name,
        "total_classes": len(model.model.names),
        "classes": model.model.names
    }


def detect_objects(image_path, model_name="yolov8"):
    """Detect objects in an image and return their class names"""
    try:
        if model_name not in MODELS:
            return {
                "error": f"Invalid model: {model_name}. Available: {list(MODELS.keys())}",
                "detections": []
            }
        
        model = MODELS[model_name]
        image = cv2.imread(image_path)
        
        if image is None:
            return {
                "error": f"Failed to load image from: {image_path}",
                "detections": []
            }
        
        result = model(image)[0]
        detections = sv.Detections.from_ultralytics(result)
        
        class_names = [
            model.model.names[class_id]
            for class_id in detections.class_id
        ]
        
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


def print_result(result, title="Result"):
    """Pretty print a result dictionary"""
    print("\n" + "=" * 70)
    print(f"  {title}")
    print("=" * 70)
    
    if "error" in result:
        print(f"❌ Error: {result['error']}")
    else:
        for key, value in result.items():
            if key == "detections" and isinstance(value, list):
                print(f"\n{key}:")
                for det in value:
                    print(f"  {det['id']}. {det['class']} - {det['confidence']:.2%}")
            elif key == "classes" and isinstance(value, dict):
                print(f"\n{key} (first 10):")
                for i in range(min(10, len(value))):
                    print(f"  {i}: {value[i]}")
            elif key == "models" and isinstance(value, dict):
                print(f"\n{key}:")
                for model_key, model_info in value.items():
                    print(f"  {model_key}:")
                    for k, v in model_info.items():
                        print(f"    {k}: {v}")
            else:
                print(f"{key}: {value}")
    print()


def main():
    """Interactive menu for testing MCP server functions"""
    while True:
        print("\n" + "=" * 70)
        print("  🔍 Object Detection MCP Server - Interactive Test")
        print("=" * 70)
        print("\nAvailable Commands:")
        print("  1. List available models")
        print("  2. Get available classes for a model")
        print("  3. Detect objects in an image")
        print("  4. Quick test with bus.jpg (both models)")
        print("  q. Quit")
        print()
        
        choice = input("Enter your choice: ").strip()
        
        if choice == 'q':
            print("\n👋 Goodbye!")
            break
        
        elif choice == '1':
            result = list_available_models()
            print_result(result, "Available Models")
        
        elif choice == '2':
            print("\nAvailable models: yolov8, rtdetr")
            model_name = input("Enter model name (default: yolov8): ").strip() or "yolov8"
            result = get_available_classes(model_name)
            print_result(result, f"Classes for {model_name}")
        
        elif choice == '3':
            image_path = input("Enter image path: ").strip()
            print("\nAvailable models: yolov8, rtdetr")
            model_name = input("Enter model name (default: yolov8): ").strip() or "yolov8"
            
            if os.path.exists(image_path):
                result = detect_objects(image_path, model_name)
                print_result(result, f"Detection Results - {model_name}")
            else:
                print(f"\n❌ Error: Image not found at {image_path}")
        
        elif choice == '4':
            if os.path.exists('bus.jpg'):
                print("\n🔍 Testing YOLOv8...")
                result1 = detect_objects('bus.jpg', 'yolov8')
                print_result(result1, "YOLOv8 Results")
                
                print("\n🔍 Testing RT-DETR...")
                result2 = detect_objects('bus.jpg', 'rtdetr')
                print_result(result2, "RT-DETR Results")
            else:
                print("\n❌ Error: bus.jpg not found. Download it first:")
                print("   wget https://ultralytics.com/images/bus.jpg")
        
        else:
            print("\n❌ Invalid choice. Please try again.")


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        print("\n\n👋 Goodbye!")
