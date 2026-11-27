"""Render lines of code or text in handwriting-style fonts, as cheap extra training data.

    python synth_data.py --fonts-dir data/fonts/train --out data/synth --count 5000            # generated code
    python synth_data.py --fonts-dir data/fonts/train --out data/prose --text-dir path/to/files

Use text and fonts whose licenses allow it. A score on rendered lines only approximates real handwriting.
"""
import argparse
import random
from pathlib import Path
from typing import Optional

from PIL import Image, ImageDraw, ImageFont, ImageOps

from augment import augment
from code_lines import generate_lines
from data import SYNTHETIC_PREFIX, write_manifest

TEXT_SUFFIXES = {".py", ".js", ".ts", ".java", ".c", ".cpp", ".h", ".swift", ".go", ".rs", ".txt", ".md"}


def collect_lines(folder: Path, min_chars: int = 4, max_chars: int = 48) -> list[str]:
    """Unique printable-ASCII lines of a usable length, without their indentation."""
    lines = set()
    for path in folder.rglob("*"):
        if not path.is_file() or path.suffix.lower() not in TEXT_SUFFIXES:
            continue
        for line in path.read_text(encoding="utf-8", errors="ignore").splitlines():
            line = " ".join(line.split())
            if min_chars <= len(line) <= max_chars and line.isascii() and line.isprintable():
                lines.add(line)
    return sorted(lines)


def render_line(text: str, font: ImageFont.FreeTypeFont, pad: int = 16) -> Image.Image:
    left, top, right, bottom = font.getbbox(text)
    image = Image.new("RGB", (int(right - left) + 2 * pad, int(bottom - top) + 2 * pad), "white")
    ImageDraw.Draw(image).text((pad - left, pad - top), text, font=font, fill=(20, 20, 20))
    return image


def missing_glyphs(font: ImageFont.FreeTypeFont, characters: str) -> set[str]:
    """Characters the font can't draw (they come out blank or as the "missing" box, which would mislabel a line)."""
    tofu = render_line("￿", font).tobytes()
    missing = set()
    for c in set(characters) - {" "}:
        drawn = render_line(c, font)
        if drawn.tobytes() == tofu or ImageOps.invert(drawn.convert("L")).getbbox() is None:
            missing.add(c)
    return missing


def generate(text_dir: Optional[Path], fonts_dir: Path, out: Path, count: int, seed: int = 0) -> int:
    """With no `text_dir`, the lines are generated code."""
    lines = collect_lines(text_dir) if text_dir else generate_lines(count, seed)
    fonts = sorted(p for p in fonts_dir.iterdir() if p.suffix.lower() in {".ttf", ".otf"})
    if not lines:
        raise ValueError(f"No usable text lines under {text_dir}")
    if not fonts:
        raise ValueError(f"No .ttf or .otf fonts in {fonts_dir}")
    rng = random.Random(seed)
    (out / "images").mkdir(parents=True, exist_ok=True)
    characters = "".join(set("".join(lines)))
    unsupported = {p: missing_glyphs(ImageFont.truetype(str(p), 48), characters) for p in fonts}
    rows = []
    for i in range(count):
        text = rng.choice(lines) if text_dir else lines[i]
        usable = [p for p in fonts if not unsupported[p] & set(text)]
        if not usable:
            continue
        font_path = rng.choice(usable)
        font = ImageFont.truetype(str(font_path), size=rng.randint(40, 72))
        name = f"images/{i:06d}.png"
        augment(render_line(text, font), rng).save(out / name)
        rows.append((name, text, f"{SYNTHETIC_PREFIX}{font_path.stem}"))
    write_manifest(out / "manifest.csv", rows)
    return len(rows)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--text-dir", type=Path, help="take lines from these files instead of generating code")
    parser.add_argument("--fonts-dir", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--count", type=int, default=5000)
    parser.add_argument("--seed", type=int, default=0)
    args = parser.parse_args()
    n = generate(args.text_dir, args.fonts_dir, args.out, args.count, args.seed)
    print(f"wrote {n} synthetic lines to {args.out / 'manifest.csv'}")
