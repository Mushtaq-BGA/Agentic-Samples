"""
MCP Server exposing a PaddleOCR tool for text recognition in images.
"""

from __future__ import annotations

import json
import os
import tempfile
from pathlib import Path
from typing import Dict, List, Optional, Tuple
from urllib.parse import urlparse
import urllib.request

from fastmcp import FastMCP
from paddleocr import PaddleOCR

try:
	from paddleocr import draw_ocr
	from PIL import Image
except ImportError:  # pragma: no cover - optional dependencies
	draw_ocr = None
	Image = None


mcp = FastMCP("PaddleOCR Server")

# Initialize PaddleOCR once so model weights are cached for future calls.
ocr = PaddleOCR(
	use_doc_orientation_classify=False,
	use_doc_unwarping=False,
	use_textline_orientation=False,
	lang="en"
)


def _is_url(path: str) -> bool:
	parsed = urlparse(path)
	return parsed.scheme in {"http", "https"}


def _download_image(url: str) -> Tuple[str, Optional[tempfile.NamedTemporaryFile]]:
	tmp_file = tempfile.NamedTemporaryFile(delete=False, suffix=os.path.splitext(url)[-1] or ".jpg")
	request = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
	with urllib.request.urlopen(request) as response:  # nosec - trusted url provided by user
		tmp_file.write(response.read())
	tmp_file.close()
	return tmp_file.name, tmp_file


def _prepare_image(image_path: str) -> Tuple[str, Optional[tempfile.NamedTemporaryFile]]:
	if _is_url(image_path):
		return _download_image(image_path)

	resolved = Path(image_path).expanduser().resolve()
	if not resolved.is_file():
		raise FileNotFoundError(f"Image not found: {image_path}")
	return str(resolved), None


def _ensure_output_dir(output_dir: Optional[str]) -> Path:
	path = Path(output_dir) if output_dir else Path.cwd() / "paddleocr_outputs"
	path.mkdir(parents=True, exist_ok=True)
	return path


def _parse_ocr_result(result: List[Dict[str, object]]) -> Tuple[List[Dict[str, object]], int, List[str]]:
	pages: List[Dict[str, object]] = []
	total_detections = 0
	aggregated_text: List[str] = []

	for page_index, page in enumerate(result, start=1):
		rec_texts = list(page.get("rec_texts", []))
		rec_scores = list(page.get("rec_scores", []))
		dt_polys = list(page.get("dt_polys", []))
		page_lines: List[Dict[str, object]] = []

		for line_index, text in enumerate(rec_texts, start=1):
			score = float(rec_scores[line_index - 1]) if line_index - 1 < len(rec_scores) else None
			polygon = []
			
			# Extract bounding box coordinates if available
			if line_index - 1 < len(dt_polys):
				poly = dt_polys[line_index - 1]
				if isinstance(poly, (list, tuple)) and len(poly) >= 4:
					polygon = [{"x": float(point[0]), "y": float(point[1])} for point in poly[:4]]

			page_lines.append(
				{
					"line": line_index,
					"text": text,
					"confidence": score,
					"polygon": polygon,
				}
			)
			aggregated_text.append(text)

		total_detections += len(page_lines)
		pages.append(
			{
				"page": page.get("page_index") or page_index,
				"line_count": len(page_lines),
				"lines": page_lines,
			}
		)

	return pages, total_detections, aggregated_text


def _save_visualization(image_path: str, pages: List[Dict[str, object]], output_dir: Path) -> Optional[str]:
	if draw_ocr is None or Image is None:
		return None

	image = Image.open(image_path).convert("RGB")

	if not pages:
		annotated = image
	else:
		boxes = []
		texts = []
		scores = []

		for page in pages:
			for line in page.get("lines", []):
				polygon = line.get("polygon", [])
				if len(polygon) == 4:
					boxes.append([[point["x"], point["y"]] for point in polygon])
				else:
					boxes.append([[point.get("x", 0.0), point.get("y", 0.0)] for point in polygon])
				texts.append(line.get("text", ""))
				confidence = line.get("confidence")
				scores.append(confidence if confidence is not None else 0.0)

		annotated_array = draw_ocr(image, boxes, texts, scores)
		annotated = Image.fromarray(annotated_array)

	output_path = output_dir / "ocr_result.png"
	annotated.save(output_path)
	return str(output_path)


def _save_json(data: Dict[str, object], output_dir: Path) -> str:
	output_path = output_dir / "ocr_result.json"
	output_path.write_text(json.dumps(data, ensure_ascii=False, indent=2))
	return str(output_path)


def _run_ocr_impl(
	image_path: str,
	save_visualization: bool = False,
	save_json: bool = False,
	output_dir: Optional[str] = None,
) -> Dict[str, object]:
	"""Recognize text in an image using PaddleOCR."""

	temp_file: Optional[tempfile.NamedTemporaryFile] = None
	prepared_path = None

	try:
		prepared_path, temp_file = _prepare_image(image_path)
		raw_result = [dict(page) for page in ocr.predict(input=prepared_path)]
		pages, total_detections, aggregated_text = _parse_ocr_result(raw_result)

		response: Dict[str, object] = {
			"success": True,
			"image_source": image_path,
			"processed_image_path": prepared_path,
			"page_count": len(pages),
			"total_detections": total_detections,
			"pages": pages,
			"text_lines": aggregated_text,
			"text_block": "\n".join(aggregated_text),
		}

		outputs: Dict[str, Optional[str]] = {
			"visualization_path": None,
			"json_path": None,
		}

		if save_visualization or save_json:
			target_dir = _ensure_output_dir(output_dir)

			if save_visualization:
				outputs["visualization_path"] = _save_visualization(prepared_path, pages, target_dir)

			if save_json:
				outputs["json_path"] = _save_json(response, target_dir)

			response["output_dir"] = str(target_dir)

		response.update(outputs)
		return response

	except FileNotFoundError as exc:
		return {
			"success": False,
			"error": f"Image file not found: {exc}",
			"error_type": "file_not_found"
		}
	except (urllib.error.URLError, urllib.error.HTTPError) as exc:
		return {
			"success": False,
			"error": f"Failed to download image from URL: {exc}",
			"error_type": "url_error"
		}
	except PermissionError as exc:
		return {
			"success": False,
			"error": f"Permission denied accessing file or directory: {exc}",
			"error_type": "permission_error"
		}
	except OSError as exc:
		return {
			"success": False,
			"error": f"System error processing image: {exc}",
			"error_type": "system_error"
		}
	except Exception as exc:
		return {
			"success": False,
			"error": f"Unexpected error during OCR processing: {exc}",
			"error_type": "general_error"
		}
	finally:
		if temp_file is not None:
			try:
				os.unlink(temp_file.name)
			except OSError:
				pass


def run_ocr(
    image_path: str,
    save_visualization: bool = False,
    save_json: bool = False,
    output_dir: Optional[str] = None,
) -> Dict[str, object]:
	"""Programmatic wrapper around the OCR implementation."""

	return _run_ocr_impl(
		image_path=image_path,
		save_visualization=save_visualization,
		save_json=save_json,
		output_dir=output_dir,
	)


@mcp.tool(name="run_ocr")
def run_ocr_tool(
    image_path: str,
    save_visualization: bool = False,
    save_json: bool = False,
    output_dir: Optional[str] = None,
) -> Dict[str, object]:
	"""MCP-exposed tool that delegates to the OCR implementation.
	
	Args:
		image_path: Path to image file or URL
		save_visualization: Whether to save an annotated image with detected text
		save_json: Whether to save results as JSON file
		output_dir: Directory to save output files (defaults to ./paddleocr_outputs)
	"""

	return _run_ocr_impl(
		image_path=image_path,
		save_visualization=save_visualization,
		save_json=save_json,
		output_dir=output_dir,
	)


if __name__ == "__main__":
	mcp.run()
