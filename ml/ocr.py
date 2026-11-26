"""Loading TrOCR, reading images with it, and scoring the results."""
import jiwer
import torch
from transformers import TrOCRProcessor, VisionEncoderDecoderModel

from data import load_image

DEFAULT_MODEL = "microsoft/trocr-small-handwritten"


def load(name_or_path: str = DEFAULT_MODEL, max_length: int = 64):
    """(processor, model). Works for a Hugging Face model name or a folder saved by train.py."""
    processor = TrOCRProcessor.from_pretrained(name_or_path)
    model = VisionEncoderDecoderModel.from_pretrained(name_or_path)
    generation = model.generation_config
    # Keep the checkpoint's own start token (changing it would break what it learned). Depending on the transformers
    # version it is stored on the model config, the generation config or the decoder config; training reads the first.
    candidates = (getattr(model.config, "decoder_start_token_id", None), generation.decoder_start_token_id,
                  getattr(model.config.decoder, "decoder_start_token_id", None), processor.tokenizer.cls_token_id)
    start = next(c for c in candidates if c is not None)
    model.config.decoder_start_token_id = generation.decoder_start_token_id = start
    model.config.pad_token_id = generation.pad_token_id = processor.tokenizer.pad_token_id
    generation.eos_token_id = processor.tokenizer.sep_token_id
    generation.max_length = max_length
    return processor, model


@torch.no_grad()
def transcribe(processor, model, images: list, beams: int = 4, batch_size: int = 8) -> list[str]:
    device = "cuda" if torch.cuda.is_available() else "cpu"
    model.to(device).eval()
    texts = []
    for start in range(0, len(images), batch_size):
        batch = [load_image(i) for i in images[start:start + batch_size]]
        pixels = processor(images=batch, return_tensors="pt").pixel_values.to(device)
        ids = model.generate(pixels, num_beams=beams)
        texts += processor.batch_decode(ids, skip_special_tokens=True)
    return texts


def score(references: list[str], predictions: list[str]) -> dict:
    """Character and word error rates (lower is better; 0 is perfect) and the share of exact lines."""
    exact = sum(r.strip() == p.strip() for r, p in zip(references, predictions))
    return {
        "cer": jiwer.cer(references, predictions),
        "wer": jiwer.wer(references, predictions),
        "exact": exact / len(references),
    }
