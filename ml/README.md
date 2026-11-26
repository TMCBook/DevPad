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
python synth_data.py --text-dir path/to/code --fonts-dir path/to/fonts --out data/synth --count 20000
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

A small run made it **worse**. Always compare with the baseline on the same lines. Real gains are expected from data the
model hasn't seen, mainly code (synthetic lines from `synth_data.py`). There is no real handwritten-code test set yet,
so accuracy on handwritten code can't be measured until someone writes a few dozen lines to score against.

To run on a free GPU, open `colab_train.ipynb` in Google Colab.

## How scores work
- **CER** (character error rate): wrong, missing and extra characters divided by the true length. Lower is better.
- **WER**: the same for words. **exact**: share of lines read perfectly.
- Validation and test use writers that never appear in training. Synthetic lines are only used for training.

## Limits
- One line at a time. Splitting a page into lines is not written yet.
- Indentation is not read: infer it from where the line starts on the page.
- The processor resizes every image to a square, so very long lines are squeezed. Keep lines short.

## Files
| File | Purpose |
|---|---|
| `train.py`, `eval_model.py`, `predict.py` | Fine-tune, score, read one line |
| `prepare_data.py`, `synth_data.py` | Build manifests from IAM or stroke files; render synthetic lines |
| `render_strokes.py` | API strokes to line image (same function for training and inference) |
| `data.py`, `augment.py`, `ocr.py` | Manifest and dataset, distortions, model loading and scoring |
| `colab_train.ipynb` | Baseline, first training run and comparison on a free Colab GPU |
