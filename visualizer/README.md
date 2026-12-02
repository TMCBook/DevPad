# Playground and visualizer

Write Python by hand or keyboard, run it, and step through it like Python Tutor: the line that just ran and the
next one, every function call's variables, the objects they point to (with arrows), and the printed output.

## Try it on your computer
From the repo root (any Python 3.11+, nothing to install):

```
python visualizer/serve.py
```

Open <http://127.0.0.1:8765>.

- **Type** tab: a page of **code blocks**. Press **Run** on a block (or Ctrl+Enter in it) to run it and step
  through it. Blocks share variables in the order you run them, like Jupyter: run Block 1, then Block 2 can use
  what Block 1 made. **Restart** forgets every variable. When a block calls a function from an earlier block, the
  viewer shows that block's code while it runs.
- **Write** tab: write code with a pen, touchscreen or mouse, one line of code per ruled line, and press
  **Read handwriting**. The code it read appears as a new block in the Type tab, to correct before you run it. This needs the
  recognition service running too (see below).
- Step with the buttons, the slider, or the left and right arrow keys. **Back to blocks** goes back.
- **Run on this computer** uses the backend's runner (`backend/app/runner`) through `serve.py`. **Run in the
  browser** runs the same tracer inside the page with Pyodide (Python for the browser), so no server runs the code;
  the first run downloads Python (about 10 MB, needs internet) and later runs start at once.

### Handwriting
In a second terminal (needs the packages in `ml/requirements.txt`; the model downloads on first start):

```
cd ml
python serve.py                                  # or: python serve.py --model outputs/run1/best
```

`serve.py` here forwards handwriting to it at `http://127.0.0.1:8800` (change with `--recognizer`).

## Files
| File | |
|---|---|
| `index.html` | The whole page: handwriting pad, editor and viewer. No libraries |
| `runner-worker.js` | Runs `tracer.py` in the browser with Pyodide, in a worker that can be stopped after 5 seconds |
| `serve.py` | Serves the page and `tracer.py`, answers `POST /api/run`, and forwards `POST /api/recognize` |

## Using it from the app
The page doesn't care where a trace comes from. To show one from the backend's `POST /run` (or
`POST .../cells/{id}/run`), load `index.html?embed=1` (which hides the editor and pad) in a web view and call
`DevPadVisualizer.showTrace(trace)`. On iOS, that is a `WKWebView` and `evaluateJavaScript`.

Running in the browser is the safer choice for real users: each person's code runs on their own device, so a public
server never runs anyone's code. The iPad app can do the same with `runner-worker.js` in a web view.
