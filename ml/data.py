"""Training data: a CSV manifest with the columns image,text,writer (image paths are relative to the manifest)."""
import csv
import random
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable, Optional

from PIL import Image

FIELDS = ("image", "text", "writer")
SYNTHETIC_PREFIX = "font:"      # writer ids of rendered (not handwritten) lines


@dataclass(frozen=True)
class Sample:
    image: Any          # a path, or an already loaded PIL image
    text: str
    writer: str


def read_manifest(path) -> list[Sample]:
    path = Path(path)
    with path.open(newline="", encoding="utf-8") as fh:
        reader = csv.DictReader(fh)
        missing = set(FIELDS) - set(reader.fieldnames or [])
        if missing:
            raise ValueError(f"{path}: missing column(s) {sorted(missing)}")
        samples = []
        for line, row in enumerate(reader, start=2):
            if not (row["text"] or "").strip():
                continue
            image = path.parent / row["image"]
            if not image.is_file():
                raise FileNotFoundError(f"{path} line {line}: no image at {image}")
            samples.append(Sample(image, row["text"], row["writer"] or "unknown"))
    return samples


def write_manifest(path, rows: list[tuple[str, str, str]]) -> None:
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", newline="", encoding="utf-8") as fh:
        writer = csv.writer(fh)
        writer.writerow(FIELDS)
        writer.writerows(rows)


def load_hub(name: str, split: str, limit: Optional[int] = None, seed: int = 0) -> list[Sample]:
    """A split of a Hugging Face dataset with `image` and `text` columns ([] if it has no such split).

    With `limit`, a random subset (the same one for the same seed), not just the first rows.
    """
    from datasets import load_dataset

    hub = load_dataset(name)
    if split not in hub:
        return []
    rows = hub[split]
    if limit and limit < len(rows):
        rows = rows.shuffle(seed=seed).select(range(limit))
    return [Sample(r["image"], r["text"], "hub") for r in rows]


def split_by_writer(samples: list[Sample], val_fraction=0.1, test_fraction=0.1, seed=0):
    """Split into (train, val, test) so that no real writer appears in two of them.

    Splitting by line would let the model be tested on handwriting it trained on, which makes the score look much
    better than it is for a new person. Synthetic lines go to train only: val and test measure real handwriting.
    """
    real: dict[str, list[Sample]] = {}
    train, val, test = [], [], []
    for s in samples:
        if s.writer.startswith(SYNTHETIC_PREFIX):
            train.append(s)
        else:
            real.setdefault(s.writer, []).append(s)
    if len(real) < 3:
        raise ValueError(f"Need at least 3 real writers to split by writer, found {len(real)}")

    writers = sorted(real)
    random.Random(seed).shuffle(writers)
    total = sum(len(v) for v in real.values())
    for i, w in enumerate(writers):
        left = len(writers) - i     # writers not yet assigned, including this one
        if not test or (len(test) < total * test_fraction and left > 2):
            test.extend(real[w])
        elif not val or (len(val) < total * val_fraction and left > 1):
            val.extend(real[w])
        else:
            train.extend(real[w])
    return train, val, test


def encode_label(tokenizer, text: str, decoder_start_id: int, max_length: int) -> list[int]:
    """Token ids for the decoder to predict, padded with -100 (ignored by the loss).

    The model builds the decoder input by putting `decoder_start_id` in front of these. The TrOCR handwritten
    checkpoints start with the end-of-sequence token and predict the text directly, so the tokenizer's leading
    <s> is removed unless the model actually starts with it.
    """
    ids = list(tokenizer(text, truncation=True, max_length=max_length).input_ids)
    if ids and ids[0] == tokenizer.cls_token_id:
        ids = ids[1:]
    return ids + [-100] * (max_length - len(ids))


class LineDataset:
    """Map-style dataset for the Trainer: pixel_values + labels for one line of handwriting."""

    def __init__(self, samples: list[Sample], processor, decoder_start_id: int, max_length: int = 64,
                 augment: Optional[Callable[[Image.Image], Image.Image]] = None):
        self.samples, self.processor, self.augment = samples, processor, augment
        self.decoder_start_id, self.max_length = decoder_start_id, max_length

    def __len__(self) -> int:
        return len(self.samples)

    def __getitem__(self, i: int) -> dict:
        import torch

        sample = self.samples[i]
        image = load_image(sample.image)
        if self.augment:
            image = self.augment(image)
        pixels = self.processor(images=image, return_tensors="pt").pixel_values[0]
        labels = encode_label(self.processor.tokenizer, sample.text, self.decoder_start_id, self.max_length)
        return {"pixel_values": pixels, "labels": torch.tensor(labels)}


def load_image(source) -> Image.Image:
    """RGB image from a path or PIL image; transparent pixels become white paper."""
    image = source if isinstance(source, Image.Image) else Image.open(source)
    if image.mode in ("RGBA", "LA") or "transparency" in image.info:
        image = image.convert("RGBA")
        paper = Image.new("RGBA", image.size, "white")
        image = Image.alpha_composite(paper, image)
    return image.convert("RGB")
