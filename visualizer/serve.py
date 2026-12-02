"""Local visualizer: write Python, run it, and step through it like Python Tutor.

    python visualizer/serve.py            then open http://127.0.0.1:8765

Uses the backend's runner (backend/app/runner) directly, with no sign-in or database, so it only listens on this
computer (127.0.0.1). Standard library only: any Python 3.11+ works, no install needed.
"""
import argparse
import json
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "backend"))
from app.runner import run_code  # noqa: E402

MAX_CODE_CHARS = 20_000


class Handler(BaseHTTPRequestHandler):
    def _send(self, status: int, body: bytes, content_type: str):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def _json(self, status: int, data):
        self._send(status, json.dumps(data).encode(), "application/json")

    def do_GET(self):
        if self.path.split("?")[0] in ("/", "/index.html"):
            self._send(200, (HERE / "index.html").read_bytes(), "text/html; charset=utf-8")
        else:
            self._json(404, {"detail": "Not found"})

    def do_POST(self):
        if self.path != "/api/run":
            return self._json(404, {"detail": "Not found"})
        length = int(self.headers.get("Content-Length") or 0)
        if length > MAX_CODE_CHARS * 4:
            return self._json(413, {"detail": "Code is too long"})
        try:
            code = json.loads(self.rfile.read(length))["code"]
        except (ValueError, KeyError, TypeError):
            return self._json(400, {"detail": 'Send {"code": "..."}'})
        if not isinstance(code, str) or len(code) > MAX_CODE_CHARS:
            return self._json(400, {"detail": f"Code must be text of at most {MAX_CODE_CHARS} characters"})
        self._json(200, run_code(code))

    def log_message(self, fmt, *args):
        sys.stderr.write("%s\n" % (fmt % args))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--port", type=int, default=8765)
    args = parser.parse_args()
    server = ThreadingHTTPServer(("127.0.0.1", args.port), Handler)
    print(f"DevPad visualizer: http://127.0.0.1:{args.port}  (Ctrl+C to stop)")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
