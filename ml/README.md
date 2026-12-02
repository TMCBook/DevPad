# Handwriting recognition (fine-tuned TrOCR)

Reads one line of handwriting (text or code). We start from a pretrained
[TrOCR](https://huggingface.co/microsoft/trocr-small-handwritten) checkpoint and fine-tune it.

## Setup
```
cd ml
python -m venv .venv
.venv/Scripts/activate            # Windows; macOS/Linux: source .venv/bin/activate
pip install -r requirements.txt
pytest tests                      # data pipeline only; no model download
```
Training needs a GPU to be practical (free Colab or Kaggle, or campus machines). For a CUDA build of PyTorch, follow
<https://pytorch.org/get-started/locally/> first. A CPU is fine for the scripts' sanity checks and for reading single lines.

On Colab: upload or clone this folder, `pip install -r requirements.txt`, and save `--out` to Google Drive so a
disconnect doesn't lose the checkpoint.

## Datasets
| Dataset | Contents | Terms | Get it |
|---|---|---|---|
| IAM Handwriting Database | English; 657 writers, 13,353 text lines | Non-commercial research; registration | <https://fki.tic.heia-fr.ch/databases/iam-handwriting-database> |
| Teklia/IAM-line (copy of IAM lines) | 6,482 train / 976 validation / 2,915 test line images | Tagged MIT on the card, but it is IAM data: follow IAM's terms | <https://huggingface.co/datasets/Teklia/IAM-line> |
| CVL | English and German; about 310 writers (word boxes, so it needs cropping into lines) | CC BY-NC 3.0, research only | <https://cvl.tuwien.ac.at/research/cvl-databases/an-off-line-database-for-writer-retrieval-writer-identification-and-word-spotting/> |
| IAM On-Line | Pen strokes, for a future stroke model | Non-commercial research; registration | <https://fki.tic.heia-fr.ch/databases/iam-on-line-handwriting-database> |
| Your team's handwriting | Especially code, which the public sets lack | Get each writer's consent | `prepare_data.py strokes` |
| Synthetic | Code lines drawn in handwriting-style fonts | Check the text and font licenses | `synth_data.py` |

IAM and CVL are **non-commercial**: a model trained on them shouldn't go into a commercial product without checking.

## Data format
Every script reads a CSV manifest with the columns `image,text,writer` (image paths relative to the CSV), one line of
writing per image.

```
python prepare_data.py iam     path/to/IAM          data/iam/manifest.csv
python prepare_data.py strokes path/to/json_folder  data/team/manifest.csv
python fetch_fonts.py                                             # handwriting-style Google Fonts
python synth_data.py --fonts-dir data/fonts/train   --out data/code_train --count 8000 --seed 1   # generated code
python synth_data.py --fonts-dir data/fonts/heldout --out data/code_test  --count 500  --seed 3   # unseen styles
```
No handwriting samples of your own are needed: real handwriting comes from IAM, and code comes from `code_lines.py`
drawn in handwriting-style fonts. Mix them with
`train.py --hf Teklia/IAM-line --add-manifest data/code_train/manifest.csv`. (`--text-dir` renders your own files instead.)

A score on `code_test` measures unseen **fonts**, not real handwritten code. Treat it as an approximation.

```
Stroke files use the API's stroke format, one handwritten line per file:
```json
{"writer": "ana", "text": "x = [1, 2]", "strokes": [{"tool": "pen", "width": 2.5, "points": [{"x": 10, "y": 20}]}]}
```
The app doesn't record what a drawing says yet, so these labeled files need a small collection tool (not written yet).

## Train, evaluate, read
```
# 1. sanity check: the model should memorize 16 lines (validation CER near 0). If not, fix the pipeline first.
python train.py --manifest data/team/manifest.csv --overfit 16

# 2. baseline before training
python train.py --hf Teklia/IAM-line --limit 2000          # quick trial run
python eval_model.py --manifest data/team/manifest.csv     # untrained model on your handwriting

# 3. real run (your manifests are split by writer into train / validation / test)
python train.py --manifest data/iam/manifest.csv data/team/manifest.csv data/synth/manifest.csv --out outputs/run1

# 4. compare on writers the model never saw
python eval_model.py --manifest outputs/run1/test.csv
python eval_model.py --manifest outputs/run1/test.csv --model outputs/run1/best

# 5. read one line (image, or stroke JSON)
python predict.py line.png --model outputs/run1/best
```
Useful options: `--freeze-encoder` (less GPU memory), `--batch-size`, `--lr`, `--epochs`, `--max-length` (raise it for
long lines).

## First results, and what they mean
The `*-handwritten` TrOCR checkpoints were **already fine-tuned on IAM**, so training on IAM again has little to add.
A pipeline trial on a CPU (100 IAM test lines, greedy decoding):

| Model | CER | WER | Exact lines |
|---|---|---|---|
| Starting model | 5.3% | 13.6% | 42% |
| After 1 epoch on 160 IAM lines (learning rate 3e-5) | 7.7% | 18.4% | 29% |

A small run on IAM alone made it **worse**. Always compare with the baseline on the same lines.

Mixing IAM with synthetic code helped a lot (CPU run: 120 IAM + 240 synthetic code lines, 2 epochs, learning rate 1e-5):

| Test set | Starting model: CER / exact | After: CER / exact |
|---|---|---|
| Synthetic code in 2 unseen fonts (80 lines) | 26.7% / 2.5% | **3.7% / 67.5%** |
| IAM test lines (100) | 5.3% / 42% | 5.0% / 40% |

Read the code score carefully: the test lines are drawn with fonts, and come from the **same generator** as the training
lines (unseen styles, familiar vocabulary and line shapes). Real handwritten code will score worse, and can't be measured
until someone writes a few dozen lines to score against.

To run on a free GPU, open `colab_train.ipynb` in Google Colab.

## How scores work
- **CER** (character error rate): wrong, missing and extra characters divided by the true length. Lower is better.
- **WER**: the same for words. **exact**: share of lines read perfectly.
- Validation and test use writers that never appear in training. Synthetic lines are only used for training.

## Reading a whole page of code
The model reads one line. `page_to_code.py` handles the rest:
1. **Split into lines:** strokes are sorted by the height of their middles, and a jump of more than half a tall
   letter's height starts a new line (so short and tall letters in joined-up writing stay together). Small marks
   (dots, commas, dashes) are added to the nearest line afterwards, so they can't start a line of their own.
2. **Read each line** with the model.
3. **Indentation:** line starts close together (within about one letter height) count as the same level, and a line
   is never more than one level deeper than the one above it. Each level becomes four spaces.

`serve.py` runs this as a small web service for the backend:
```
python serve.py --model outputs/run1/best        # listens on http://127.0.0.1:8800
```
Then start the backend with `RECOGNIZER_URL=http://127.0.0.1:8800` and call
`POST .../cells/{cell_id}/recognize`. Keep the service private: it has no sign-in, so only the backend should reach it.

`tests/test_page_to_code.py` checks the line splitting, the indentation, the punctuation cleanup and the service
with a fake model (no torch).

### First whole-page results (2026-12-02)
A 6-line program (a function with a loop) was drawn as pen strokes with three single-stroke Hershey fonts (print,
joined-up script, cursive) and read by the base `microsoft/trocr-small-handwritten` on a CPU. These are font strokes,
not real handwriting, so treat them as a first check.

| | Print | Script | Cursive |
|---|---|---|---|
| Lines found | 6 / 6 | 6 / 6 | 6 / 6 |
| Indentation right | 6 / 6 | 6 / 6 | 6 / 6 |
| Lines read exactly | 3 / 6 | 2 / 6 | 2 / 6 |

Splitting and indentation work. The characters are the weak part: the base model has never seen code, so it reads
`=` as `-`, `+` as `t`, and loses `[` `]`. It also spaces out punctuation (`total ( nums ) :`), which `tidy()` in
`page_to_code.py` undoes. Next: fine-tune on code (`train.py` with the synthetic code lines) and serve that model with
`serve.py --model outputs/<run>/best`, then measure on pages written by hand in the playground (`visualizer/`).

## Limits
- The line splitter expects roughly horizontal lines with some space between them. Lines that touch or slope
  steeply can be merged.
- Indentation comes from position only. It doesn't yet use the code itself (for example, that a line ending in `:`
  should be followed by a deeper one).
- The processor resizes every image to a square, so very long lines are squeezed. Keep lines short.

## Files
| File | Purpose |
|---|---|
| `train.py`, `eval_model.py`, `predict.py` | Fine-tune, score, read one line |
| `prepare_data.py`, `synth_data.py` | Build manifests from IAM or stroke files; render synthetic lines |
| `render_strokes.py` | API strokes to line image (same function for training and inference) |
| `data.py`, `augment.py`, `ocr.py` | Manifest and dataset, distortions, model loading and scoring |
| `colab_train.ipynb` | Baseline, first training run and comparison on a free Colab GPU |
| `page_to_code.py`, `serve.py` | A whole page: split into lines, read, indent; and the service the backend calls |
