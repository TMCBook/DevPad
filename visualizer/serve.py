"""Local DevPad playground: write code by hand or keyboard, run it, and step through it like Python Tutor.

    python visualizer/serve.py            then open http://127.0.0.1:8765

Code runs either here (with the backend's runner, backend/app/runner) or in the browser (Pyodide). Handwriting is
read by the recognition service in ml/serve.py, if it is running (--recognizer, default http://127.0.0.1:8800).
No sign-in or database, so it only listens on this computer (127.0.0.1). Standard library only: no install needed.
"""
import argparse
import json
import sys
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HERE = Path(__file__).resolve().parent
BACKEND = HERE.parent / "backend"
sys.path.insert(0, str(BACKEND))
from app.runner import run_code  # noqa: E402

MAX_CODE_CHARS = 20_000
MAX_BODY_BYTES = 5 * 1024 * 1024
STATIC = {
    "/": (HERE / "index.html", "text/html; charset=utf-8"),
    "/index.html": (HERE / "index.html", "text/html; charset=utf-8"),
    "/runner-worker.js": (HERE / "runner-worker.js", "text/javascript; charset=utf-8"),
    "/tracer.py": (BACKEND / "app" / "runner" / "tracer.py", "text/plain; charset=utf-8"),
}


class Handler(BaseHTTPRequestHandler):
    recognizer = "http://127.0.0.1:8800"

    def _send(self, status: int, body: bytes, content_type: str):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def _json(self, status: int, data):
        self._send(status, json.dumps(data).encode(), "application/json")

    def _body(self):
        length = int(self.headers.get("Content-Length") or 0)
        if length > MAX_BODY_BYTES:
            raise ValueError("Request is too large")
        return json.loads(self.rfile.read(length))

    def do_GET(self):
        static = STATIC.get(self.path.split("?")[0])
        if static:
            self._send(200, static[0].read_bytes(), static[1])
        else:
            self._json(404, {"detail": "Not found"})

    def do_POST(self):
        if self.path == "/api/run":
            return self._run()
        if self.path == "/api/recognize":
            return self._recognize()
        self._json(404, {"detail": "Not found"})

    def _run(self):
        try:
            body = self._body()
            code, history = body["code"], body.get("history") or []
        except (ValueError, KeyError, TypeError, AttributeError):
            return self._json(400, {"detail": 'Send {"code": "...", "history": ["...", ...]}'})
        if not isinstance(code, str) or not isinstance(history, list) or not all(isinstance(h, str) for h in history):
            return self._json(400, {"detail": "code must be text and history a list of texts"})
        if len(code) + sum(len(h) for h in history) > MAX_CODE_CHARS:
            return self._json(400, {"detail": f"Code (with earlier blocks) can be at most {MAX_CODE_CHARS} characters"})
        self._json(200, run_code(code, history=history))

    def _recognize(self):
        try:
            strokes = self._body()["strokes"]
        except (ValueError, KeyError, TypeError):
            return self._json(400, {"detail": 'Send {"strokes": [...]}'})
        request = urllib.request.Request(f"{self.recognizer}/recognize", data=json.dumps({"strokes": strokes}).encode(),
                                         headers={"Content-Type": "application/json"}, method="POST")
        try:
            with urllib.request.urlopen(request, timeout=120) as response:
                return self._send(200, response.read(), "application/json")
        except urllib.error.HTTPError as e:
            return self._send(e.code, e.read(), "application/json")
        except (urllib.error.URLError, TimeoutError):
            return self._json(503, {"detail": f"The handwriting recognizer isn't running at {self.recognizer}. "
                                              "Start it with: cd ml, then python serve.py"})

    def log_message(self, fmt, *args):
        sys.stderr.write("%s\n" % (fmt % args))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--recognizer", default=Handler.recognizer, help="address of ml/serve.py")
    args = parser.parse_args()
    Handler.recognizer = args.recognizer.rstrip("/")
    server = ThreadingHTTPServer(("127.0.0.1", args.port), Handler)
    print(f"DevPad playground: http://127.0.0.1:{args.port}  (Ctrl+C to stop)")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
