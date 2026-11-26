"""Score a model on a manifest and show where it does worst.

    python eval_model.py --manifest outputs/trocr/test.csv                          # starting-model baseline
    python eval_model.py --manifest outputs/trocr/test.csv --model outputs/trocr/best
    python eval_model.py --hf Teklia/IAM-line --split test --limit 500
"""
import argparse
import csv
from pathlib import Path

import ocr
from data import load_hub, read_manifest


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    source = p.add_mutually_exclusive_group(required=True)
    source.add_argument("--manifest", type=Path)
    source.add_argument("--hf", help="Hugging Face dataset with image,text columns")
    p.add_argument("--split", default="test", help="split to score with --hf")
    p.add_argument("--model", default=ocr.DEFAULT_MODEL)
    p.add_argument("--beams", type=int, default=4)
    p.add_argument("--batch-size", type=int, default=8)
    p.add_argument("--limit", type=int)
    p.add_argument("--predictions", type=Path, help="also write every reference/prediction pair to this CSV")
    p.add_argument("--worst", type=int, default=10)
    args = p.parse_args(argv)

    if args.hf:
        samples = load_hub(args.hf, args.split, args.limit)
    else:
        samples = read_manifest(args.manifest)[:args.limit]
    if not samples:
        raise SystemExit("No lines to score")
    processor, model = ocr.load(args.model)
    predictions = ocr.transcribe(processor, model, [s.image for s in samples], args.beams, args.batch_size)
    references = [s.text for s in samples]
    result = ocr.score(references, predictions)
    print(f"{len(samples)} lines | CER {result['cer']:.3f} | WER {result['wer']:.3f} | exact {result['exact']:.1%}")

    ranked = sorted(zip(references, predictions, samples), key=lambda t: -ocr.score([t[0]], [t[1]])["cer"])
    print("\nworst lines:")
    for reference, prediction, sample in ranked[:args.worst]:
        print(f"  [{sample.writer}] expected {reference!r}\n  {'':{len(sample.writer) + 2}} got      {prediction!r}")

    if args.predictions:
        args.predictions.parent.mkdir(parents=True, exist_ok=True)
        with args.predictions.open("w", newline="", encoding="utf-8") as fh:
            writer = csv.writer(fh)
            writer.writerow(["image", "writer", "expected", "predicted"])
            names = (i if args.hf else s.image for i, s in enumerate(samples))   # Hub images have no path
            writer.writerows((n, s.writer, r, q) for n, r, q, s in zip(names, references, predictions, samples))
    return result


if __name__ == "__main__":
    main()
