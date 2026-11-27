"""Fine-tune TrOCR on lines of handwriting.

    # sanity check first: the model should memorize 16 lines (CER near 0)
    python train.py --manifest data/team/manifest.csv --overfit 16

    # real run: your manifests are split by writer into train / validation / test
    python train.py --manifest data/iam/manifest.csv data/team/manifest.csv data/synth/manifest.csv

    # or start from a ready-made split on the Hugging Face Hub (columns: image, text)
    python train.py --hf Teklia/IAM-line

The best checkpoint (lowest validation CER) is saved to <out>/best.
"""
import argparse
import random
from functools import partial
from pathlib import Path

import torch
from transformers import Seq2SeqTrainer, Seq2SeqTrainingArguments, default_data_collator, set_seed

import ocr
from augment import augment
from data import LineDataset, load_hub, read_manifest, split_by_writer, write_manifest


def parse_args(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    source = p.add_mutually_exclusive_group(required=True)
    source.add_argument("--manifest", nargs="+", type=Path, help="CSV manifest(s) with image,text,writer")
    source.add_argument("--hf", help="Hugging Face dataset with train/validation splits of image,text")
    p.add_argument("--add-manifest", nargs="+", type=Path, default=[],
                   help="extra training lines (e.g. synthetic code mixed with --hf); not affected by --limit")
    p.add_argument("--add-val-manifest", nargs="+", type=Path, default=[], help="extra validation lines")
    p.add_argument("--model", default=ocr.DEFAULT_MODEL, help="starting checkpoint (name or folder)")
    p.add_argument("--out", type=Path, default=Path("outputs/trocr"))
    p.add_argument("--epochs", type=float, default=5)
    p.add_argument("--batch-size", type=int, default=8)
    p.add_argument("--lr", type=float, default=3e-5)
    p.add_argument("--max-length", type=int, default=64, help="longest line, in tokens")
    p.add_argument("--freeze-encoder", action="store_true", help="train only the text decoder (faster, less memory)")
    p.add_argument("--no-augment", action="store_true")
    p.add_argument("--overfit", type=int, metavar="N", help="sanity check: train and score on the same N lines")
    p.add_argument("--limit", type=int, help="use at most this many training lines (for quick trials)")
    p.add_argument("--eval-limit", type=int, help="score at most this many validation and test lines")
    p.add_argument("--max-steps", type=int, default=-1, help="stop after this many steps (overrides --epochs)")
    p.add_argument("--num-workers", type=int, default=0)
    p.add_argument("--seed", type=int, default=0)
    return p.parse_args(argv)


def load_splits(args):
    if args.hf:
        return (load_hub(args.hf, "train", args.limit, args.seed),
                load_hub(args.hf, "validation", args.eval_limit, args.seed),
                load_hub(args.hf, "test", args.eval_limit, args.seed))
    samples = [s for manifest in args.manifest for s in read_manifest(manifest)]
    if args.overfit:        # any lines will do; no split is needed
        return samples, [], []
    return split_by_writer(samples, seed=args.seed)


def main(argv=None):
    args = parse_args(argv)
    set_seed(args.seed)
    train, val, test = load_splits(args)
    if args.overfit:
        train = val = train[:args.overfit]
        test = []
        args.no_augment = True
        if args.max_steps < 0:
            args.max_steps = 150
    if not args.hf:     # Hub data is already limited (randomly) when loaded
        if args.limit:
            random.Random(args.seed).shuffle(train)
            train = train[:args.limit]
        if args.eval_limit and not args.overfit:
            val, test = val[:args.eval_limit], test[:args.eval_limit]
    if not args.overfit:
        train = train + [s for m in args.add_manifest for s in read_manifest(m)]
        val = val + [s for m in args.add_val_manifest for s in read_manifest(m)]
    if not train or not val:
        raise SystemExit("Training and validation data must both be non-empty")
    print(f"lines: train={len(train)} validation={len(val)} test={len(test)}")
    args.out.mkdir(parents=True, exist_ok=True)
    if test and not args.hf:    # keep the held-out writers on disk so eval_model.py can score them later
        write_manifest(args.out / "test.csv", [(str(Path(s.image).resolve()), s.text, s.writer) for s in test])

    processor, model = ocr.load(args.model, args.max_length)
    if args.freeze_encoder:
        model.encoder.requires_grad_(False)
    start_id = model.config.decoder_start_token_id
    dataset = partial(LineDataset, processor=processor, decoder_start_id=start_id, max_length=args.max_length)

    def compute_metrics(prediction):
        pad = processor.tokenizer.pad_token_id
        predicted, labels = prediction.predictions.copy(), prediction.label_ids.copy()
        predicted[predicted == -100] = pad
        labels[labels == -100] = pad
        return ocr.score(processor.batch_decode(labels, skip_special_tokens=True),
                         processor.batch_decode(predicted, skip_special_tokens=True))

    # With a step limit (and for --overfit), score once at the end instead of every epoch.
    strategy = "no" if args.max_steps > 0 else "epoch"
    training = Seq2SeqTrainingArguments(
        output_dir=str(args.out),
        num_train_epochs=args.epochs,
        max_steps=args.max_steps,
        per_device_train_batch_size=args.batch_size,
        per_device_eval_batch_size=args.batch_size,
        learning_rate=args.lr,
        weight_decay=0.01,
        eval_strategy=strategy,
        save_strategy=strategy,
        save_total_limit=2,
        load_best_model_at_end=strategy == "epoch",
        metric_for_best_model="cer",
        greater_is_better=False,
        predict_with_generate=True,
        fp16=torch.cuda.is_available(),
        dataloader_num_workers=args.num_workers,
        remove_unused_columns=False,
        logging_steps=10,
        report_to="none",
        seed=args.seed,
    )
    trainer = Seq2SeqTrainer(
        model=model,
        args=training,
        train_dataset=dataset(train, augment=None if args.no_augment else augment),
        eval_dataset=dataset(val),
        data_collator=default_data_collator,
        compute_metrics=compute_metrics,
        processing_class=processor,
    )
    trainer.train()
    print("validation:", trainer.evaluate())
    if test:
        note = "the dataset's own split" if args.hf else "writers never seen in training"
        print(f"test ({note}):", trainer.evaluate(dataset(test), metric_key_prefix="test"))
    best = args.out / "best"
    trainer.save_model(str(best))
    processor.save_pretrained(str(best))
    print(f"saved model to {best}")


if __name__ == "__main__":
    main()
