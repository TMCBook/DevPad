# DevPad app (Flutter)

The notetaking app: a library of folders and notebooks, pages you draw on (pen, highlighter, eraser, Apple Pencil
pressure), and **code blocks** on pages. In a code block you type or handwrite Python, press **Run**, and see the output
under the block. Blocks on a page share variables in the order you run them (like Jupyter); **Restart** forgets them.
The eye button steps through the last run in the visualizer.

One codebase for iPad, Android and the web. The older Swift version in `../demo/` is paused.

## What works where
| | Web (Chrome) | iPad | Android |
|---|---|---|---|
| Library, drawing, code blocks, autosave | yes (tested) | written, not built yet | written, not built yet |
| Run on the device (Pyodide) | yes (tested): a browser worker | hidden web view | hidden web view |
| Run on the server | yes (when the server allows it) | yes | yes |
| Visualizer | yes (tested) | web view | web view |
| Reader: Apple | no | yes (native code, see below) | no |
| Reader: Google ML Kit | no | yes | yes |
| Reader: MyScript | the browser may block it | yes, with keys | yes, with keys |
| Reader: DevPad model | yes (tested) | yes | yes |

The first run on a device downloads Python (about 10 MB, needs internet). If Python can't load, the run goes to the
server instead. The server only runs code when it has `RUNNER_ENABLED=1`, and that runner isn't a sandbox, so keep it
off on a public server.

## Try it on this computer: one command
From the repo root:

```
.\start-app.cmd
```

It starts the backend (with a local database and code running on), the handwriting model if `ml/.venv` exists, and
opens the app in Chrome, signed in as a local test user. Press `q` in that window to stop everything. Add
`-NoHandwriting` to skip the handwriting model. The backend's output is in `app/.local/backend.log`.

Needs Flutter and the backend's Python environment (`backend/.venv`); the script says what's missing. Your notebooks
are kept in `app/.local/devpad.db` (not in git) between runs.

## Run it in Chrome against another backend
Needs Flutter (`flutter doctor` should show Chrome).

```
cd app
flutter run -d chrome --dart-define=DEVPAD_API_URL=http://127.0.0.1:8000 --dart-define=SUPABASE_URL=https://<project-ref>.supabase.co --dart-define=SUPABASE_ANON_KEY=<publishable key>
```

The backend must allow the app's address: set `CORS_ORIGINS` on the backend (the default `*` allows everything).

### Testing without Supabase
For a local backend started with `JWT_SECRET=<any long random text>`, make a token with that secret and build with it
instead of Supabase (never do this with a real secret or a shared server):

```
cd backend
.venv\Scripts\python -c "import jwt, time; print(jwt.encode({'sub': 'local-tester', 'exp': int(time.time()) + 7*86400}, '<the same secret>', algorithm='HS256'))"
cd ..\app
flutter run -d chrome --dart-define=DEVPAD_API_URL=http://127.0.0.1:8000 --dart-define=DEVPAD_DEV_TOKEN=<the token>
```

For the DevPad handwriting model, also run `ml/serve.py` and start the backend with
`RECOGNIZER_URL=http://127.0.0.1:8800`. To run code on the server, add `RUNNER_ENABLED=1`.

## Build for iPad (needs a Mac, or a cloud Mac service such as Codemagic)
1. `cd app`, then `flutter build ios` (or open `ios/Runner.xcworkspace` in Xcode and press Run).
2. In Xcode, add `ios/Runner/HandwritingChannel.swift` to the Runner target (right-click Runner > Add Files, tick
   Runner). It is Apple's handwriting reader; without it the app doesn't build, because `AppDelegate.swift` uses it.
3. ML Kit needs iOS 15.5 or newer: in `ios/Podfile` set `platform :ios, '15.5'`, then `cd ios && pod install`.
4. Signing: pick your team under Signing & Capabilities.

None of the iPad-only code (the hidden Python web view, the visualizer web view, ML Kit, Apple's reader) has been built
yet, so expect a few fixes on the first build.

## Settings (`--dart-define`)
| Name | What |
|---|---|
| `DEVPAD_API_URL` | The backend, default `http://localhost:8000` |
| `SUPABASE_URL`, `SUPABASE_ANON_KEY` | Sign-in (the publishable key is public by design) |
| `DEVPAD_DEV_TOKEN` | Local testing only: skip Supabase and use this token |
| `MYSCRIPT_APP_KEY`, `MYSCRIPT_HMAC_KEY` | The MyScript reader (developer.myscript.com). Keys in an app can be pulled out of it, so real users should go through the backend instead. The request format is from MyScript's docs; check it on first use |

## Files
| Path | What it does |
|---|---|
| `lib/main.dart` | App start, sign-in gate, one library per sign-in |
| `lib/config.dart` | Settings and the page size (820 x 1100 points) |
| `lib/api/` | Wire types and the API client (bearer token, 429 retry, error messages) |
| `lib/auth/` | Supabase sign-in (or the test token) and the sign-in screen |
| `lib/library/` | `LibraryStore` (loads and saves everything, autosave) and the folder / notebook screens |
| `lib/ink/` | The drawing surface, stroke painting, and paper backgrounds |
| `lib/editor/` | The notebook editor and the code block (editor, handwriting area, output) |
| `lib/run/` | Running code (browser worker, iPad web view, server), outputs and Restart, the visualizer |
| `lib/handwriting/` | Line splitting and indentation (same rules as `ml/page_to_code.py`) and the four readers |
| `ios/Runner/HandwritingChannel.swift` | Apple's Vision text reader, called from Dart |
| `assets/runner/runner.html` | The hidden page that runs Python on iPad and Android |
| `web/devpad/`, `assets/` | Copies of `tracer.py`, `runner-worker.js` and the visualizer. After changing the originals, run `python app/tool/sync_assets.py`; a test fails until you do |

## Tests
```
flutter analyze
flutter test
```
The tests cover line splitting and indentation (the same cases as the Python tests), auto-indent in the code editor,
and that the copied web files match their originals.
