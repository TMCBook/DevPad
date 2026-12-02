# Visualizer

Step through Python code like Python Tutor: the line that just ran and the next one, every function call's
variables, the objects they point to (with arrows), and the printed output.

## Try it on your computer
From the repo root (any Python 3.11+, nothing to install):

```
python visualizer/serve.py
```

Open <http://127.0.0.1:8765>, write or keep the sample code, and press **Visualize** (or Ctrl+Enter). Step with the
buttons, the slider, or the left and right arrow keys. **Edit code** goes back to the editor.

`serve.py` uses the backend's runner (`backend/app/runner`) directly, with no sign-in or database, so it only
listens on this computer.

## Files
| File | |
|---|---|
| `index.html` | The whole viewer: one page, no libraries |
| `serve.py` | Serves the page and answers `POST /api/run` with a trace |

## Using it from the app
The page doesn't care where a trace comes from. To show one from the backend's `POST /run` (or
`POST .../cells/{id}/run`), load `index.html?embed=1` (which hides the editor) in a web view and call
`DevPadVisualizer.showTrace(trace)`. On iOS, that is a `WKWebView` and `evaluateJavaScript`.
