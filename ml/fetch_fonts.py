"""Download handwriting-style fonts from the Google Fonts repository (open licenses, see each font's folder there).

    python fetch_fonts.py                 # into data/fonts/train and data/fonts/heldout

The held-out fonts are never used for training, so a test set drawn with them shows how the model handles a style
it hasn't seen.
"""
import argparse
import urllib.parse
import urllib.request
from pathlib import Path

from PIL import ImageFont

BASE = "https://raw.githubusercontent.com/google/fonts/main/"
FONTS = {
    "train": [
        "ofl/caveat/Caveat[wght].ttf",
        "ofl/kalam/Kalam-Regular.ttf",
        "ofl/patrickhand/PatrickHand-Regular.ttf",
        "ofl/indieflower/IndieFlower-Regular.ttf",
        "ofl/architectsdaughter/ArchitectsDaughter-Regular.ttf",
        "ofl/gochihand/GochiHand-Regular.ttf",
        "ofl/shadowsintolight/ShadowsIntoLight.ttf",
        "ofl/gloriahallelujah/GloriaHallelujah.ttf",
        "ofl/neucha/Neucha.ttf",
        "ofl/itim/Itim-Regular.ttf",
    ],
    "heldout": [
        "ofl/handlee/Handlee-Regular.ttf",
        "ofl/delius/Delius-Regular.ttf",
    ],
}


def fetch(destination: Path) -> int:
    failed = 0
    for group, paths in FONTS.items():
        folder = destination / group
        folder.mkdir(parents=True, exist_ok=True)
        for path in paths:
            target = folder / Path(path).name
            try:
                if not target.is_file():
                    with urllib.request.urlopen(BASE + urllib.parse.quote(path), timeout=30) as response:
                        target.write_bytes(response.read())
                ImageFont.truetype(str(target), 32)     # make sure it really is a font
                print(f"  {group:8} {target.name}")
            except OSError as error:
                target.unlink(missing_ok=True)
                failed += 1
                print(f"  FAILED   {path}: {error}")
    return failed


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--out", type=Path, default=Path("data/fonts"))
    failures = fetch(parser.parse_args().out)
    print("done" if not failures else f"done, {failures} font(s) failed")
