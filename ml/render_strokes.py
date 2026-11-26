"""Render DevPad strokes (the API's JSON format) as the black-on-white line image TrOCR reads.

    python render_strokes.py cell.json line.png

The input is a list of strokes, or an object with a "strokes" key (such as a cell from the API). One image should
hold one line of writing. Use this same function for training data and at inference time.
"""
import argparse
import json
from pathlib import Path

from PIL import Image, ImageDraw

MIN_BOX = 20.0          # page units; stops a lone dash or dot from being scaled up to fill the image
MAX_WIDTH = 4096


def strokes_to_image(strokes: list[dict], height: int = 128, pad: int = 12, supersample: int = 2) -> Image.Image:
    """Highlighter and eraser strokes aren't writing, so they are skipped. Ink color is ignored."""
    ink = [s for s in strokes if s.get("tool", "pen") == "pen" and s.get("points")]
    if not ink:
        raise ValueError("No pen strokes to render")
    xs = [p["x"] for s in ink for p in s["points"]]
    ys = [p["y"] for s in ink for p in s["points"]]
    box_w, box_h = max(xs) - min(xs), max(ys) - min(ys)

    scale = (height - 2 * pad) / max(box_h, MIN_BOX)
    scale = min(scale, (MAX_WIDTH - 2 * pad) / max(box_w, 1.0))
    width = max(int(round(box_w * scale)) + 2 * pad, height)
    # Center the writing (matters when it is shorter than the image, or narrower than the minimum width).
    left = (width - box_w * scale) / 2 - min(xs) * scale
    top = (height - box_h * scale) / 2 - min(ys) * scale

    k = supersample
    canvas = Image.new("L", (width * k, height * k), 255)
    draw = ImageDraw.Draw(canvas)
    for s in ink:
        line = max(2.0, min(float(s.get("width", 2.0)) * scale, height / 12)) * k
        points = [((p["x"] * scale + left) * k, (p["y"] * scale + top) * k) for p in s["points"]]
        if len(points) > 1:
            draw.line(points, fill=0, width=int(round(line)), joint="curve")
        r = line / 2
        for x, y in (points[0], points[-1]):        # round ends; also draws single-point dots
            draw.ellipse((x - r, y - r, x + r, y + r), fill=0)
    return canvas.resize((width, height), Image.Resampling.LANCZOS).convert("RGB")


def load_strokes(path) -> list[dict]:
    data = json.loads(Path(path).read_text(encoding="utf-8"))
    return data["strokes"] if isinstance(data, dict) else data


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("strokes_json")
    parser.add_argument("output_png")
    args = parser.parse_args()
    strokes_to_image(load_strokes(args.strokes_json)).save(args.output_png)
    print(f"wrote {args.output_png}")
