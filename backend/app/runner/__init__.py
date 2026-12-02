"""Runs user code in a separate Python process with time, memory and output limits, and returns its trace.

This package doesn't import the rest of the app, so the local visualizer server can use it on its own.

The limits stop runaway programs (infinite loops, huge lists). They are NOT a security sandbox: the code can still
read files and open network connections as the server's user. Only turn it on (RUNNER_ENABLED=1) where that is
acceptable, such as on your own machine or for a small trusted group, or run it inside a locked-down container.
"""
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

TRACER = Path(__file__).with_name("tracer.py")
DEFAULT_TIMEOUT_SECONDS = 5.0
DEFAULT_MAX_STEPS = 1000
MEMORY_LIMIT_BYTES = 512 * 1024 * 1024
MAX_OUTPUT_BYTES = 20 * 1024 * 1024


def _limit_child():  # Linux and macOS only: runs in the child just before Python starts
    import resource
    resource.setrlimit(resource.RLIMIT_AS, (MEMORY_LIMIT_BYTES, MEMORY_LIMIT_BYTES))
    resource.setrlimit(resource.RLIMIT_FSIZE, (0, 0))          # can't write files


def _failure(code: str, kind: str, message: str) -> dict:
    return {"code": code, "block": "1", "blocks": {"1": {"label": "This block", "code": code}}, "steps": [],
            "stdout": "", "truncated": False, "error": {"type": kind, "message": message, "line": None, "block": "1"}}


def run_code(code: str, *, history: list[str] | None = None, timeout: float = DEFAULT_TIMEOUT_SECONDS,
             max_steps: int = DEFAULT_MAX_STEPS) -> dict:
    """Run Python `code` and return its trace (the format is described in tracer.py).

    `history` is the code of the blocks run before it on the same page. They run first, without being recorded, so
    `code` sees their variables. The time limit covers them too."""
    env = {"PYTHONIOENCODING": "utf-8", "PYTHONDONTWRITEBYTECODE": "1"}
    if os.name == "nt":
        env["SYSTEMROOT"] = os.environ.get("SYSTEMROOT", r"C:\Windows")   # Python can't start without it
    with tempfile.TemporaryDirectory(prefix="devpad-run-") as workdir:
        try:
            done = subprocess.run(
                [sys.executable, "-I", "-B", str(TRACER)],
                input=json.dumps({"code": code, "history": history or [], "max_steps": max_steps}).encode(),
                capture_output=True, timeout=timeout, cwd=workdir, env=env,
                preexec_fn=_limit_child if os.name == "posix" else None,
            )
        except subprocess.TimeoutExpired:
            return _failure(code, "Timeout", f"Stopped after {timeout:g} seconds")
    if len(done.stdout) > MAX_OUTPUT_BYTES:
        return _failure(code, "OutputLimit", "The trace was too large to return")
    try:
        return json.loads(done.stdout)
    except ValueError:
        if b"MemoryError" in done.stderr:
            return _failure(code, "MemoryError", "The program used too much memory")
        return _failure(code, "RunnerError", "The program stopped unexpectedly")
