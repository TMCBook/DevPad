"""Turn raw data into a training manifest (image,text,writer).

    python prepare_data.py iam     path/to/IAM          data/iam/manifest.csv
    python prepare_data.py strokes path/to/json_folder  data/team/manifest.csv

`iam` expects the official download: ascii/lines.txt, ascii/forms.txt and lines/<a01>/<a01-000u>/<id>.png.
`strokes` expects one JSON file per handwritten line: {"writer": "ana", "text": "x = 1", "strokes": [...]}.
"""
import argparse
import json
import os
from pathlib import Path

from data import write_manifest
from render_strokes import strokes_to_image


def _records(path: Path):
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.strip() and not line.startswith("#"):
            yield line


def prepare_iam(root: Path, manifest: Path, include_bad_segmentation: bool = False) -> int:
    # forms.txt: <form id> <writer id> ...
    writers = {parts[0]: parts[1] for parts in (r.split() for r in _records(root / "ascii" / "forms.txt"))}
    rows, missing = [], 0
    # lines.txt: <line id> <ok|err> <gray> <components> <x> <y> <w> <h> <words joined by |>
    for record in _records(root / "ascii" / "lines.txt"):
        parts = record.split(" ", 8)
        line_id, status, text = parts[0], parts[1], parts[8].replace("|", " ")
        if status != "ok" and not include_bad_segmentation:
            continue
        first, second = line_id.split("-")[:2]
        form = f"{first}-{second}"
        image = root / "lines" / first / form / f"{line_id}.png"
        if not image.is_file():
            missing += 1
            continue
        rows.append((_relative(image, manifest), text, f"iam:{writers.get(form, form)}"))
    if missing:
        print(f"warning: {missing} lines had no image and were skipped")
    write_manifest(manifest, rows)
    return len(rows)


def prepare_strokes(folder: Path, manifest: Path) -> int:
    rows = []
    for source in sorted(folder.glob("*.json")):
        item = json.loads(source.read_text(encoding="utf-8"))
        text = (item.get("text") or "").strip()
        if not text or not item.get("writer"):
            print(f"warning: skipped {source.name} (needs both \"writer\" and \"text\")")
            continue
        try:
            image = strokes_to_image(item["strokes"])
        except (KeyError, ValueError) as error:
            print(f"warning: skipped {source.name}: {error}")
            continue
        out = manifest.parent / "images" / f"{source.stem}.png"
        out.parent.mkdir(parents=True, exist_ok=True)
        image.save(out)
        rows.append((_relative(out, manifest), text, item["writer"]))
    write_manifest(manifest, rows)
    return len(rows)


def _relative(image: Path, manifest: Path) -> str:
    return Path(os.path.relpath(image.resolve(), manifest.parent.resolve())).as_posix()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("source_type", choices=["iam", "strokes"])
    parser.add_argument("source", type=Path)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("--include-bad-segmentation", action="store_true", help="IAM: keep lines marked 'err'")
    args = parser.parse_args()
    if args.source_type == "iam":
        count = prepare_iam(args.source, args.manifest, args.include_bad_segmentation)
    else:
        count = prepare_strokes(args.source, args.manifest)
    print(f"wrote {count} lines to {args.manifest}")
