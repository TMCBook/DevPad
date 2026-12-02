> **Paused (2026-12-02):** the app moved to Flutter, in `../app/`. This Swift version is kept for reference.

# iOS app (SwiftUI + PencilKit)

A native iPad/iPhone notetaking app: a library of folders and notebooks, and an editor with a real
PencilKit canvas (pen, marker, eraser, lasso, colors via Apple's tool picker), paper templates,
and a page strip. Users sign in with Supabase, and the library, pages and ink are stored through the
backend API (see "Backend connection" below). Pages can hold **code blocks** you type or handwrite Python in, run on
the iPad, and step through in the visualizer (see "Code blocks" below). It has not been built yet (written on a PC
with no Swift toolchain), so expect to fix a few compiler errors on first build.

Requires a Mac with Xcode 16 or newer. Deployment target: iOS 16.0 or newer.

## One-time setup

1. In Xcode: File > New > Project > iOS > App. Name it `Notes`, Interface: SwiftUI,
   Language: Swift, Storage: None. Save it inside this `demo/` folder.
2. Delete the two default files Xcode created (`ContentView.swift` and `NotesApp.swift`;
   choose Move to Trash).
3. In the project's General tab, set Minimum Deployments to iOS 16.0.
4. Drag every `.swift` file and the `Auth/`, `Networking/` and `CodeBlocks/` folders from `demo/` into the Xcode
   project navigator. Leave "Copy items if needed" unchecked so the files stay in the repo folder, choose
   "Create groups", and make sure the `Notes` target is ticked.
5. Add three web files the same way (unchecked "Copy items", `Notes` target ticked), so they are bundled with the app:
   `demo/Resources/runner.html`, `backend/app/runner/tracer.py` and `visualizer/index.html`. Check they appear under
   Build Phases > Copy Bundle Resources (not Compile Sources).

## Run

- Pick an iPad simulator (for example iPad Pro 11-inch) and press Run (Cmd+R). In the simulator you
  can draw with the mouse because the canvas accepts any input.
- On a real iPad with an Apple Pencil: plug it in, select it as the run destination, and set your
  Team under Signing & Capabilities (a free Apple ID works; the install expires after about 7 days).
- For the real app, change `canvas.drawingPolicy = .anyInput` to `.pencilOnly` in
  `PageCanvasView.swift` so fingers don't draw.

## Backend connection (`Networking/`)

The HTTP calls the client makes are exercised by `backend/scripts/smoke_test.py` (HS256 and Supabase-style ES256/JWKS).

1. Drag the `Networking/` and `Auth/` folders into the Xcode project, like the other sources.
2. Add the Supabase Swift SDK: File > Add Package Dependencies > `https://github.com/supabase/supabase-swift`
   (2.x), and add the `Supabase` product to the `Notes` target.
3. In Info.plist add:
   - `SUPABASE_URL`: `https://<project-ref>.supabase.co`
   - `SUPABASE_ANON_KEY`: the project's anon/publishable key (public by design, safe to ship)
   - `DEVPAD_API_URL`: the backend, default `http://localhost:8000`. The simulator reaches the Mac at
     localhost. A real iPad needs the Mac's LAN IP plus an App Transport Security exception for http,
     or a deployed https URL.
4. In Supabase: Authentication > Providers > Email. For quick testing turn off "Confirm email", or confirm
   from the email link after signing up.
5. Configure the backend for the same project (see `backend/README.md`, "Supabase").

How it fits together: `NotesApp` shows `SignInView` until `AuthStore` reports a session, then builds a
`LibraryStore` (one per sign-in) around an `APIClient` whose token comes from the Supabase SDK, which
refreshes it automatically. The views call `LibraryStore`, which applies changes on the server first and
the screen second. Drawing autosaves about a second after the last stroke, and again when you leave the
editor or the app goes to the background.

Things to know:
- The library is not one nested tree on the server: `listFolders(parentId:)` and `listNotebooks(folderId:)`
  return one level at a time (nil = library root). A folder's contents load when it is opened.
- A page's ink is stored as strokes in the page's first `ink` cell. Code blocks are `code` cells; typed-text cells are ignored
  for now. Pages have optional titles (More menu > Rename page), shown under the thumbnails.
- Notebook cover thumbnails show blank paper until the notebook has been opened in this session.
- Ink is converted to simple strokes (position, time, pressure, color, width). Pencil tilt and the exact ink
  type are not stored: marker comes back as a marker, every other pen as a pen.
- A page holds at most 5,000 strokes and ~5 MB per save.

| File | What it does |
|---|---|
| `Networking/APIConfiguration.swift` | Base URL, token provider, timeout |
| `Networking/APIClient.swift` | One method per endpoint, bearer auth, 429 retry, error mapping |
| `Networking/APIModels.swift` | Wire types and request bodies (`Patch` sends explicit `null`) |
| `Networking/APIError.swift` | Status codes mapped to `APIError`, FastAPI error body parsing |
| `Networking/StrokeCodec.swift` | `PKDrawing` <-> API strokes |
| `Networking/LibraryStore.swift` | Loads and changes the library through the API, debounced autosave |
| `Auth/AuthService.swift` | Supabase SDK wrapper, Info.plist settings, access token |
| `Auth/AuthStore.swift` | Sign-in state for the UI |
| `Auth/SignInView.swift` | Email + password sign-in / sign-up screen |

## Files

| File | What it does |
|---|---|
| `NotesApp.swift` | App entry, navigation, holds the mock library |
| `Models.swift` | Folder / Notebook / NotePage (a page holds a PencilKit `PKDrawing`) |
| `SampleData.swift` | Fake handwritten sample pages built from real PencilKit strokes |
| `PaperView.swift` | Paper templates and the page thumbnail view |
| `PageCanvasView.swift` | PencilKit canvas wrapper + tool picker |
| `FolderView.swift` | Folder/notebook grid |
| `EditorView.swift` | Page canvas, toolbar, page strip |
| `NewNotebookSheet.swift` | New-notebook sheet |

## Code blocks (`CodeBlocks/`)

Tap the `</>` button in the editor's toolbar to add a code block to the page. In a block:
- **Drag the header** to move it, and the bottom-right corner to resize it. Its place is saved on the server (`frame`).
- **Keyboard / pencil switch:** type code (Tab adds four spaces, Return keeps the indent; the Pencil can write into the
  text with Apple's Scribble too), or handwrite on the ruled lines, one line of code per line, indenting by starting further
  right. **Read** turns the handwriting into code and switches to typing so you can fix it. The handwriting stays.
- **Run** runs the block. The printed output (or the error) shows under the block. Blocks on a page share variables in the
  order you run them, like Jupyter. **Restart** in the gear menu forgets them.
- **The eye button** opens the visualizer for the last run: step through each line, the variables, and the objects they
  point to.

The **gear menu** has the settings, remembered on the device:
- *Read handwriting with:* Apple (on iPad, default), Google ML Kit, MyScript, or DevPad model (server).
- *Run code:* On this iPad (default) or On the server.

### How running works
`PyodideRunner` keeps a hidden web view with `runner.html`, which loads Pyodide (Python for the web, ~10 MB from the
jsDelivr CDN the first time, so the first run needs internet) and the same `tracer.py` the server uses. A run that takes
over 5 seconds can't be interrupted, so the web view is thrown away and rebuilt; the page's earlier blocks are replayed
quietly to get the variables back. If Python can't load on the iPad, the run is tried on the server.

The server runs code only when it has `RUNNER_ENABLED=1` (see `backend/README.md`), and that runner is not a sandbox, so
leave it off on a public server.

### Handwriting readers
| Reader | Setup |
|---|---|
| Apple (Vision) | Nothing. Works offline. |
| Google ML Kit | ML Kit for iOS comes through CocoaPods: in `demo/`, create a `Podfile` with `platform :ios, '16.0'`, `target 'Notes' do` / `pod 'GoogleMLKit/DigitalInkRecognition'` / `end`, run `pod install`, then open `Notes.xcworkspace`. Without it the app still builds and says ML Kit isn't installed. The model (~20 MB) downloads the first time. |
| MyScript | A free account at developer.myscript.com gives an application key and HMAC key. Add them to Info.plist as `MYSCRIPT_APP_KEY` and `MYSCRIPT_HMAC_KEY`. The request format follows MyScript's REST docs from memory: check it against their current docs on first use. Keys in an app can be extracted, so for real users send this through the backend. |
| DevPad model | The backend needs `RECOGNIZER_URL` pointing at `ml/serve.py` (see `ml/README.md`). |

Apple, ML Kit and MyScript read on the iPad one line at a time; `InkLayout` splits the lines and works out indentation
with the same rules as `ml/page_to_code.py`.

### Files
| File | What it does |
|---|---|
| `CodeBlocks/CodeBlockView.swift` | The block: header, code editor, handwriting area, output |
| `CodeBlocks/CodeRunner.swift` | `PyodideRunner` (on the iPad), `ServerRunner`, and `RunCoordinator` (outputs, per-page variables, Restart) |
| `CodeBlocks/HandwritingReader.swift` | The reader dropdown's engines and `InkLayout` (lines, indentation, tidy-up) |
| `CodeBlocks/VisualizerView.swift` | The visualizer sheet (`visualizer/index.html` in a web view) |
| `Resources/runner.html` | The hidden page that runs Python (keep in step with `visualizer/runner-worker.js`) |

## Building it the first time (checklist)
It has **never been compiled**: it was written on a PC without a Swift toolchain.
1. Follow "One-time setup" (including the three web files) and "Backend connection".
2. Build and fix compile errors. Likely spots: the Supabase calls in `Auth/`, `StrokeCodec.swift`, the web view calls
   in `CodeRunner.swift` (`callAsyncJavaScript`), and the ML Kit code if you add the pod.
3. Try: sign up, create a notebook, draw, add a code block, type `x = 5`, Run; add a second block with `print(x * 2)`,
   Run (expect 10); press the eye; Restart and run the second block again (expect a NameError).
4. Handwriting: switch a block to the pencil, write `print(1 + 2)`, press Read, then Run.
5. Expect: notebook covers show blank paper until opened, pencil tilt isn't saved, outputs aren't saved (they're gone when
   you leave the notebook), and a page over 5,000 strokes won't save.
