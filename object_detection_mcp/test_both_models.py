"""
Test script for both YOLOv8 and RT-DETR models
"""

import sys
import os
import cv2
import supervision as sv
from ultralytics import YOLO, RTDETR

print("=" * 70)
print("Multi-Model Object Detection Test")
print("=" * 70)
print()

# Load both models
print("Loading models...")
print("  [1/2] Loading YOLOv8s...")
yolo_model = YOLO('yolov8s.pt')
print("  ✅ YOLOv8s loaded")

print("  [2/2] Loading RT-DETR-L...")
rtdetr_model = RTDETR('rtdetr-l.pt')
print("  ✅ RT-DETR-L loaded")
print()

models = {
    'yolov8': yolo_model,
    'rtdetr': rtdetr_model
}


def test_model(model_name, model, image_path):
    """Test a specific model on an image"""
    print("=" * 70)
    print(f"Testing {model_name.upper()}")
    print("=" * 70)
    
    if not os.path.exists(image_path):
        print(f"❌ Error: Image not found at {image_path}")
        return
    
    try:
        # Read the image
        image = cv2.imread(image_path)
        
        if image is None:
            print(f"❌ Error: Failed to load image")
            return
        
        print(f"✅ Image: {image_path}")
        print(f"   Dimensions: {image.shape[1]}x{image.shape[0]} pixels")
        print()
        print("Running detection...")
        
        # Run detection
        result = model(image)[0]
        detections = sv.Detections.from_ultralytics(result)
        
        # Get class names
        class_names = [
            model.model.names[class_id]
            for class_id in detections.class_id
        ]
        
        print(f"✅ Detection complete!")
        print()
        print(f"Results:")
        print(f"  Total detections: {len(class_names)}")
        print(f"  Unique classes: {list(set(class_names))}")
        print()
        print(f"Detailed detections:")
        
        for i, (class_name, confidence, bbox) in enumerate(
            zip(class_names, detections.confidence, detections.xyxy)
        ):
            print(f"  {i+1}. {class_name} - {confidence:.2%} confidence")
            print(f"     Box: [{bbox[0]:.1f}, {bbox[1]:.1f}, {bbox[2]:.1f}, {bbox[3]:.1f}]")
        
        print()
        
    except Exception as e:
        print(f"❌ Error: {str(e)}")
        print()


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print("Usage: python test_both_models.py <image_path>")
        print()
        print("Example:")
        print("  python test_both_models.py bus.jpg")
        print()
        print("Or download a test image first:")
        print("  wget https://ultralytics.com/images/bus.jpg")
        print("  python test_both_models.py bus.jpg")
        sys.exit(1)
    
    image_path = sys.argv[1]
    
    # Test both models
    for model_name, model in models.items():
        test_model(model_name, model, image_path)
    
    print("=" * 70)
    print("Comparison Complete!")
    print("=" * 70)
    print()
    print("Both models use the same COCO dataset classes (80 classes)")
    print("RT-DETR generally provides higher accuracy but may be slower")
    print("YOLOv8 is faster and more efficient for real-time applications")
