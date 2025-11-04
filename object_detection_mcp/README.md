# Object Detection MCP Server

An MCP (Model Context Protocol) server that provides object detection capabilities using **YOLOv8** and **RT-DETR** models.

## Features

- Detect objects in images using **YOLOv8s** (fast) or **RT-DETR-L** (accurate)
- Return class names, confidence scores, and bounding boxes
- Query available detection classes for each model
- List available models

## Models

### YOLOv8s (default)
- **Speed**: ~74ms per image
- **Best for**: Real-time applications, fast inference
- **Accuracy**: Good general-purpose detection

### RT-DETR-L
- **Speed**: ~252ms per image
- **Best for**: High-accuracy requirements
- **Accuracy**: Superior detection, especially for challenging cases
- **Note**: Transformer-based architecture, may detect more objects

## Installation

1. Install dependencies:
```bash
pip install -r requirements.txt
```

2. Both model files will be automatically downloaded on first use:
   - YOLOv8s: ~22MB
   - RT-DETR-L: ~63MB

## Usage

### Running the Server

```bash
python server.py
```

Or using FastMCP's development mode:
```bash
fastmcp dev server.py
```

### Available Tools

#### 1. `detect_objects`
Detects objects in an image and returns detailed information.

**Parameters:**
- `image_path` (str): Path to the image file
- `model_name` (str, optional): Model to use - `"yolov8"` (default) or `"rtdetr"`

**Returns:**
- `success`: Whether detection was successful
- `model_used`: Which model was used for detection
- `total_detections`: Number of objects detected
- `unique_classes`: List of unique class names found
- `detections`: Detailed list of each detection with:
  - `id`: Detection ID
  - `class`: Object class name
  - `confidence`: Detection confidence score (0-1)
  - `bbox`: Bounding box coordinates (x1, y1, x2, y2)
- `class_names`: Simple list of all detected class names

#### 2. `get_available_classes`
Returns all classes that a model can detect.

**Parameters:**
- `model_name` (str, optional): Model to query - `"yolov8"` (default) or `"rtdetr"`

**Returns:**
- `model`: Model name
- `total_classes`: Number of available classes (80 for both)
- `classes`: Dictionary of all class IDs and names

#### 3. `list_available_models`
Returns information about all available detection models.

**Returns:**
- `available_models`: List of model names
- `models`: Detailed information about each model

## Example

```python
# Detect objects using YOLOv8 (default)
result = detect_objects("/path/to/image.jpg")
print(f"Found {result['total_detections']} objects")
print(f"Classes: {result['unique_classes']}")

# Detect objects using RT-DETR
result = detect_objects("/path/to/image.jpg", model_name="rtdetr")
print(f"Model used: {result['model_used']}")
print(f"Found {result['total_detections']} objects")

# Get available classes for YOLOv8
classes = get_available_classes("yolov8")
print(f"YOLOv8 can detect {classes['total_classes']} different classes")

# List all available models
models = list_available_models()
print(f"Available models: {models['available_models']}")
```

## Testing

Test with a single model:
```bash
python test_server.py bus.jpg
```

Compare both models:
```bash
python test_both_models.py bus.jpg
```

## MCP Configuration

To use this server with an MCP client (like Claude Desktop), add to your MCP settings:

```json
{
  "mcpServers": {
    "object-detection": {
      "command": "python",
      "args": ["/home/intel/object_detection_mcp/server.py"]
    }
  }
}
```

## Dependencies

- **fastmcp**: MCP server framework
- **opencv-python**: Image processing
- **supervision**: Detection utilities
- **ultralytics**: YOLOv8 implementation

## Notes

- Both models use the COCO dataset (80 classes)
- YOLOv8s is ~3x faster than RT-DETR-L but may miss some objects
- RT-DETR-L generally provides higher accuracy and may detect more objects
- Model files are cached after first download
- Supported image formats: JPG, PNG, BMP, and other formats supported by OpenCV

## Performance Comparison (bus.jpg example)

| Model | Speed | Detections | Key Differences |
|-------|-------|------------|-----------------|
| YOLOv8s | 74ms | 5 objects | Fast, focused on high-confidence detections |
| RT-DETR-L | 252ms | 9 objects | Slower but more thorough, finds additional objects |
