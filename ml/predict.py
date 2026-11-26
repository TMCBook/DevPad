"""Read one line of handwriting from an image, or from DevPad strokes saved as JSON.

    python predict.py line.png --model outputs/trocr/best
    python predict.py cell.json
"""
import argparse
from pathlib import Path

import ocr
from render_strokes import load_strokes, strokes_to_image


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("input", type=Path, help="an image, or a .json file of strokes")
    p.add_argument("--model", default=ocr.DEFAULT_MODEL)
    p.add_argument("--beams", type=int, default=4)
    args = p.parse_args(argv)
    image = strokes_to_image(load_strokes(args.input)) if args.input.suffix.lower() == ".json" else args.input
    processor, model = ocr.load(args.model)
    print(ocr.transcribe(processor, model, [image], args.beams)[0])


if __name__ == "__main__":
    main()
