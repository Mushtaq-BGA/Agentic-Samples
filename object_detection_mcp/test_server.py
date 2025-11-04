"""
Test script for the Object Detection MCP Server
Tests the underlying detection functions directly
"""

import sys
import os
import cv2
import supervision as sv
from ultralytics import YOLO

# Load YOLO model
print("Loading YOLOv8s model...")
model = YOLO('yolov8s.pt')
print("Model loaded successfully!\n")


def test_get_available_classes():
    """Test getting available classes"""
    print("=" * 60)
    print("Test 1: Getting Available Classes")
    print("=" * 60)
    
    result = {
        "model": "yolov8s",
        "total_classes": len(model.model.names),
        "classes": model.model.names
    }
    
    print(f"Model: {result['model']}")
    print(f"Total classes: {result['total_classes']}")
    print(f"\nFirst 10 classes:")
    for i in range(min(10, len(result['classes']))):
        print(f"  {i}: {result['classes'][i]}")
    print()


def test_detect_objects(image_path: str):
    """Test object detection on an image"""
    print("=" * 60)
    print("Test 2: Object Detection")
    print("=" * 60)
    print(f"Image path: {image_path}\n")
    
    if not os.path.exists(image_path):
        print(f"❌ Error: Image not found at {image_path}")
        print("Please provide a valid image path as a command-line argument.")
        return
    
    try:
        # Read the image
        image = cv2.imread(image_path)
        
        if image is None:
            print(f"❌ Error: Failed to load image from path: {image_path}")
            return
        
        print(f"✅ Image loaded successfully")
        print(f"   Dimensions: {image.shape[1]}x{image.shape[0]} pixels\n")
        
        # Run detection
        print("Running object detection...")
        result = model(image)[0]
        detections = sv.Detections.from_ultralytics(result)
        
        # Get class names
        class_names = [
            model.model.names[class_id]
            for class_id in detections.class_id
        ]
        
        print(f"✅ Detection complete!")
        print(f"\nResults:")
        print(f"  Total detections: {len(class_names)}")
        print(f"  Unique classes: {list(set(class_names))}")
        print(f"\nDetailed detections:")
        
        for i, (class_name, confidence, bbox) in enumerate(
            zip(class_names, detections.confidence, detections.xyxy)
        ):
            print(f"  {i+1}. {class_name} - {confidence:.2%} confidence")
            print(f"     Bounding box: [{bbox[0]:.1f}, {bbox[1]:.1f}, {bbox[2]:.1f}, {bbox[3]:.1f}]")
        
        print()
        
    except Exception as e:
        print(f"❌ Error during detection: {str(e)}")


if __name__ == "__main__":
    print("=" * 60)
    print("Object Detection MCP Server - Test Script")
    print("=" * 60)
    print()
    
    # Test 1: Get available classes
    test_get_available_classes()
    
    # Test 2: Detect objects (if image path provided)
    if len(sys.argv) > 1:
        image_path = sys.argv[1]
        test_detect_objects(image_path)
    else:
        print("=" * 60)
        print("To test object detection, run:")
        print("=" * 60)
        print(f"  python test_server.py <path_to_image>")
        print()
        print("Example:")
        print(f"  python test_server.py ~/Pictures/sample.jpg")
        print()
        print("Or download a test image:")
        print(f"  wget https://ultralytics.com/images/bus.jpg")
        print(f"  python test_server.py bus.jpg")
