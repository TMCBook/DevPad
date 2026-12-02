"""Handwriting recognition service: the backend sends a cell's strokes here and gets code back.

    python serve.py --model outputs/run1/best            (default model: microsoft/trocr-small-handwritten)

Then start the backend with RECOGNIZER_URL=http://127.0.0.1:8800. Endpoints:

    POST /recognize  {"strokes": [...]}  ->  {"code": "...", "lines": [{"text": "...", "indent": 0}, ...]}
    GET  /health                         ->  {"status": "ok", "model": "..."}

It has no sign-in of its own, so keep it private: it listens on 127.0.0.1 unless you pass --host, and only the
backend should be able to reach it. A GPU is much faster, but a CPU works for a demo (a second or two per line).
"""
import argparse
import json
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from page_to_code import Reader, strokes_to_code

MAX_BODY_BYTES = 5 * 1024 * 1024


def model_reader(model: str, beams: int) -> Reader:
    """Load TrOCR once and return a reader that renders each line of strokes and reads it."""
    import ocr                                  # imported here so the rest of this file works without torch
    from render_strokes import strokes_to_image

    processor, trocr = ocr.load(model)
    lock = threading.Lock()                     # one request at a time uses the model

    def read(lines: list[list[dict]]) -> list[str]:
        images = [strokes_to_image(line) for line in lines]
        with lock:
            return ocr.transcribe(processor, trocr, images, beams)

    return read


def make_handler(reader: Reader, model_name: str):
    class Handler(BaseHTTPRequestHandler):
        def _json(self, status: int, data):
            body = json.dumps(data).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            if self.path == "/health":
                return self._json(200, {"status": "ok", "model": model_name})
            self._json(404, {"detail": "Not found"})

        def do_POST(self):
            if self.path != "/recognize":
                return self._json(404, {"detail": "Not found"})
            length = int(self.headers.get("Content-Length") or 0)
            if length > MAX_BODY_BYTES:
                return self._json(413, {"detail": "Request body too large"})
            try:
                strokes = json.loads(self.rfile.read(length))["strokes"]
                if not isinstance(strokes, list):
                    raise TypeError
            except (ValueError, KeyError, TypeError):
                return self._json(400, {"detail": 'Send {"strokes": [...]}'})
            try:
                result = strokes_to_code(strokes, reader)
            except (KeyError, TypeError, ValueError) as e:
                return self._json(422, {"detail": f"Couldn't read these strokes: {e}"})
            self._json(200, result)

        def log_message(self, fmt, *args):
            sys.stderr.write("%s\n" % (fmt % args))

    return Handler


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--model", default="microsoft/trocr-small-handwritten")
    p.add_argument("--beams", type=int, default=4)
    p.add_argument("--host", default="127.0.0.1")
    p.add_argument("--port", type=int, default=8800)
    args = p.parse_args(argv)
    print(f"Loading {args.model} ...")
    server = ThreadingHTTPServer((args.host, args.port), make_handler(model_reader(args.model, args.beams), args.model))
    print(f"Recognizer ready: http://{args.host}:{args.port}  (Ctrl+C to stop)")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
