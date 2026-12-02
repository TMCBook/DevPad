"""Run Python code and record every step, for a Python Tutor-style visualizer.

Standard library only, so the same file can run on a server, in a subprocess, or in the browser with Pyodide.
Run it as a script to read {"code": "...", "history": ["...", ...], "max_steps": 1000} as JSON on stdin and write the
trace as JSON on stdout. "history" (optional) is the code of the blocks run before this one on the same page.

Blocks on a page share variables, like a Jupyter notebook: a `Session` keeps them between runs (see Session below).

The trace (see backend/README.md, "Code runner"):

    {"code": str, "block": str, "blocks": {block: {"label": str, "code": str}},
     "steps": [Step, ...], "stdout": str, "error": Error | null, "truncated": bool}

    "block" is this run's key. "blocks" holds the code of this run and of any earlier block whose code the steps
    enter (for example a function defined in an earlier block), so the visualizer can show the right code.

    Step   = {"event": "line" | "call" | "return" | "exception", "block": str, "line": int,
              "stack": [Frame, ...]  (outermost call first, the module level is not included),
              "globals": [[name, Value], ...], "heap": {id: HeapObject}, "stdout": str,
              "exception"?: str}
    Frame  = {"id": int, "name": str, "vars": [[name, Value], ...], "return"?: Value}
    Value  = {"kind": "prim", "repr": str}  (None, bool, numbers and strings)
           | {"kind": "ref", "id": int}     (an object in "heap")
    HeapObject = {"type": "list" | "tuple" | "set" | "frozenset", "items": [Value], "more"?: int}
               | {"type": "dict", "entries": [[Value, Value]], "more"?: int}
               | {"type": "instance", "class": str, "attrs": [[name, Value]]}
               | {"type": "class", "name": str, "attrs": [[name, Value]]}
               | {"type": "function", "name": str, "params": [str]}
               | {"type": "module", "name": str}
               | {"type": "other", "class": str, "repr": str}
    Error  = {"type": str, "message": str, "line": int | null, "block": str}

"globals" includes variables made by earlier blocks. The "line" of a "line" step is the line about to run, in the
code of the step's "block". Object ids are small numbers that stay the same for the
same object across steps, so the visualizer can keep boxes in place.
"""
import builtins
import inspect
import io
import json
import os
import sys
import types

FILE_PREFIX = "<devpad:"   # each run's code is compiled as "<devpad:1>", "<devpad:2>", ...
DEFAULT_MAX_STEPS = 1000
MAX_STDOUT_CHARS = 20_000
MAX_ITEMS = 50          # items shown per list/dict/object
MAX_REPR = 200          # characters shown per primitive
MAX_HEAP_OBJECTS = 300  # objects shown per step

PRIMITIVES = (type(None), bool, int, float, complex, str)
SEQUENCES = {list: "list", tuple: "tuple", set: "set", frozenset: "frozenset"}
HIDDEN_GLOBALS = {"__builtins__", "__name__", "__doc__", "__package__", "__loader__", "__spec__", "__file__",
                  "__cached__", "__annotations__"}
# Names Python adds to a class body while it runs; not interesting to show.
HIDDEN_LOCALS = {"__module__", "__qualname__", "__firstlineno__", "__static_attributes__", "__classdictcell__",
                 "__classcell__", "__class__"}


class StepLimitReached(BaseException):
    """Raised into the user's code to stop it. BaseException, so `except Exception` doesn't swallow it."""


class CappedOutput(io.StringIO):
    def write(self, text):
        room = MAX_STDOUT_CHARS - self.tell()
        if room > 0:
            super().write(text[:room])
        return len(text)


def _short(text: str) -> str:
    return text if len(text) <= MAX_REPR else text[:MAX_REPR - 3] + "..."


def _class_name(obj) -> str:
    return type(obj).__qualname__


def _input_disabled(*_args, **_kwargs):
    raise RuntimeError("input() is not supported yet: put the values in the code instead")


class Tracer:
    """Runs one block of code in a Session and records its steps. Use Session.run or trace() rather than this."""

    def __init__(self, code: str, max_steps: int, *, session: "Session", filename: str, record: bool = True):
        self.code = code
        self.max_steps = max_steps
        self.session = session
        self.filename = filename
        self.record = record
        self.globals = session.globals
        self.steps: list[dict] = []
        self.stdout = CappedOutput()
        self.truncated = False
        self.object_ids: dict[int, int] = {}
        self.keep_alive: list = []          # stops ids from being reused for new objects during the run
        self.frame_ids: dict = {}
        self.next_frame_id = 1
        self.blocks_seen: set[str] = set()

    # ---------- encoding values ----------
    def _ref(self, obj) -> int:
        key = id(obj)
        if key not in self.object_ids:
            self.object_ids[key] = len(self.object_ids) + 1
            self.keep_alive.append(obj)
        return self.object_ids[key]

    def _value(self, obj, pending: list) -> dict:
        if isinstance(obj, PRIMITIVES) and type(obj) in PRIMITIVES:
            return {"kind": "prim", "repr": _short(repr(obj))}
        pending.append(obj)
        return {"kind": "ref", "id": self._ref(obj)}

    def _attrs(self, obj, pending: list, skip_dunder: bool) -> list:
        try:
            namespace = object.__getattribute__(obj, "__dict__")
        except Exception:
            return []
        # For classes, hide dunder attributes except methods such as __init__.
        items = [(k, v) for k, v in dict(namespace).items()
                 if isinstance(k, str) and not (skip_dunder and k.startswith("__") and k.endswith("__")
                                                and not isinstance(v, types.FunctionType))]
        return [[k, self._value(v, pending)] for k, v in items[:MAX_ITEMS]]

    def _heap_object(self, obj, pending: list) -> dict:
        kind = type(obj)
        if kind in SEQUENCES:
            items = list(obj) if kind in (list, tuple) else sorted(obj, key=repr)
            result = {"type": SEQUENCES[kind], "items": [self._value(v, pending) for v in items[:MAX_ITEMS]]}
            if len(items) > MAX_ITEMS:
                result["more"] = len(items) - MAX_ITEMS
            return result
        if kind is dict:
            entries = list(obj.items())
            result = {"type": "dict",
                      "entries": [[self._value(k, pending), self._value(v, pending)] for k, v in entries[:MAX_ITEMS]]}
            if len(entries) > MAX_ITEMS:
                result["more"] = len(entries) - MAX_ITEMS
            return result
        if isinstance(obj, (types.FunctionType, types.BuiltinFunctionType, types.MethodType)):
            try:
                params = list(inspect.signature(obj).parameters)
            except (TypeError, ValueError):
                params = []
            return {"type": "function", "name": getattr(obj, "__qualname__", "function"), "params": params}
        if isinstance(obj, types.ModuleType):
            return {"type": "module", "name": obj.__name__}
        if isinstance(obj, type):
            return {"type": "class", "name": obj.__qualname__, "attrs": self._attrs(obj, pending, skip_dunder=True)}
        if type(obj).__module__ == "builtins":   # repr of built-in types can't run the user's code
            return {"type": "other", "class": _class_name(obj), "repr": _short(repr(obj))}
        return {"type": "instance", "class": _class_name(obj), "attrs": self._attrs(obj, pending, skip_dunder=False)}

    def _snapshot_heap(self, pending: list) -> dict:
        heap: dict[str, dict] = {}
        while pending and len(heap) < MAX_HEAP_OBJECTS:
            obj = pending.pop()
            key = str(self._ref(obj))
            if key not in heap:
                heap[key] = self._heap_object(obj, pending)
        return heap

    # ---------- recording steps ----------
    def _user_frames(self, frame) -> list:
        frames = []
        while frame is not None:
            if _is_user(frame.f_code) and frame.f_code.co_name != "<module>":
                frames.append(frame)
            frame = frame.f_back
        return list(reversed(frames))

    def _frame_name(self, frame) -> str:
        return getattr(frame.f_code, "co_qualname", frame.f_code.co_name)

    def _record(self, frame, event: str, arg=None):
        pending: list = []
        stack = []
        for f in self._user_frames(frame):
            if f not in self.frame_ids:
                self.frame_ids[f] = self.next_frame_id
                self.next_frame_id += 1
            names = [k for k in f.f_locals if not (k.startswith(".") or k in HIDDEN_LOCALS)]
            entry = {"id": self.frame_ids[f], "name": self._frame_name(f),
                     "vars": [[k, self._value(f.f_locals[k], pending)] for k in names]}
            if event == "return" and f is frame:
                entry["return"] = self._value(arg, pending)
            stack.append(entry)
        global_vars = [[k, self._value(v, pending)] for k, v in self.globals.items() if k not in HIDDEN_GLOBALS]
        block = _block_key(frame.f_code.co_filename)
        self.blocks_seen.add(block)
        step = {"event": event, "block": block, "line": frame.f_lineno, "stack": stack, "globals": global_vars,
                "heap": self._snapshot_heap(pending), "stdout": self.stdout.getvalue()}
        if event == "exception":
            exc_type, exc_value = arg[0], arg[1]
            step["exception"] = f"{exc_type.__name__}: {exc_value}"
        self.steps.append(step)

    def _trace_call(self, frame, event, arg):
        if not _is_user(frame.f_code):
            return None
        if frame.f_code.co_name != "<module>":
            self._check_limit()
            self._record(frame, "call")
        return self._trace_local

    def _trace_local(self, frame, event, arg):
        if event == "exception" and isinstance(arg[1], StepLimitReached):
            return self._trace_local
        if event in ("line", "return", "exception"):
            self._check_limit()
            self._record(frame, event, arg)
            if event == "return" and frame in self.frame_ids:
                del self.frame_ids[frame]
        return self._trace_local

    def _check_limit(self):
        if len(self.steps) >= self.max_steps:
            self.truncated = True
            raise StepLimitReached()

    # ---------- running ----------
    def run(self) -> dict:
        key = _block_key(self.filename)
        result = {"code": self.code, "block": key, "blocks": {}, "steps": self.steps, "stdout": "", "error": None,
                  "truncated": False}
        try:
            compiled = compile(self.code, self.filename, "exec")
        except SyntaxError as e:
            result["error"] = {"type": "SyntaxError", "message": e.msg, "line": e.lineno, "block": key}
            result["blocks"] = {key: self.session.sources[key]}
            return result

        old_stdout, old_stderr = sys.stdout, sys.stderr
        sys.stdout = sys.stderr = self.stdout
        if self.record:
            sys.settrace(self._trace_call)
        try:
            exec(compiled, self.globals)
        except StepLimitReached:
            pass
        except BaseException as e:   # the user's error, including SystemExit and KeyboardInterrupt
            line, block = self._error_place(e)
            result["error"] = {"type": type(e).__name__, "message": str(e), "line": line, "block": block or key}
        finally:
            sys.settrace(None)
            sys.stdout, sys.stderr = old_stdout, old_stderr
        result["stdout"] = self.stdout.getvalue()
        result["truncated"] = self.truncated
        if self.truncated:
            last = self.steps[-1] if self.steps else {}
            result["error"] = {"type": "StepLimit",
                               "message": f"Stopped after {self.max_steps} steps (is there an infinite loop?)",
                               "line": last.get("line"), "block": last.get("block", key)}
        shown = self.blocks_seen | {key} | ({result["error"]["block"]} if result["error"] else set())
        result["blocks"] = {k: self.session.sources[k] for k in sorted(shown, key=int) if k in self.session.sources}
        return result

    @staticmethod
    def _error_place(error: BaseException):
        """(line, block) of the innermost place in the user's code where the error happened."""
        line = block = None
        tb = error.__traceback__
        while tb is not None:
            if _is_user(tb.tb_frame.f_code):
                line, block = tb.tb_lineno, _block_key(tb.tb_frame.f_code.co_filename)
            tb = tb.tb_next
        return line, block


def _is_user(code: types.CodeType) -> bool:
    return code.co_filename.startswith(FILE_PREFIX)


def _block_key(filename: str) -> str:
    return filename[len(FILE_PREFIX):-1]


class Session:
    """The variables of one page, kept between runs like a Jupyter notebook: a block sees what blocks run before it
    defined. Make a new Session to restart.

    Every run gets its own key ("1", "2", ...), and the trace's steps say which run's code they are in ("block"), so a
    function defined in an earlier block can still be shown at the right line when a later block calls it."""

    def __init__(self):
        user_builtins = dict(vars(builtins))
        user_builtins["input"] = _input_disabled
        self.globals: dict = {"__name__": "__main__", "__builtins__": user_builtins}
        self.sources: dict[str, dict] = {}     # run key -> {"label": ..., "code": ...}
        self.runs = 0

    def run(self, code: str, label: str | None = None, max_steps: int = DEFAULT_MAX_STEPS,
            record: bool = True) -> dict:
        """Run one block in this session and return its trace. With record=False it runs without recording steps
        (used to replay earlier blocks); its output is thrown away."""
        self.runs += 1
        key = str(self.runs)
        self.sources[key] = {"label": label or f"Block {key}", "code": code}
        return Tracer(code, max_steps, session=self, filename=f"{FILE_PREFIX}{key}>", record=record).run()


def trace(code: str, max_steps: int = DEFAULT_MAX_STEPS, history: list[str] | None = None) -> dict:
    """Trace `code` in a fresh session. `history` is the code of blocks run before it on the same page: they are run
    first, without recording, so `code` sees their variables (how the server, which keeps nothing between requests,
    shares variables between blocks)."""
    session = Session()
    for i, earlier in enumerate(history or []):
        session.run(earlier, label=f"Earlier block {i + 1}", record=False)   # errors in it are ignored
    return session.run(code, label="This block", max_steps=max_steps)


def main():
    request = json.loads(sys.stdin.read())
    # Keep a private copy of the real stdout for the result, and point file descriptor 1 at nothing, so code that
    # writes to the process's stdout directly can't corrupt the JSON.
    out = os.fdopen(os.dup(1), "w", encoding="utf-8")
    devnull = os.open(os.devnull, os.O_WRONLY)
    os.dup2(devnull, 1)
    sys.__stdout__ = sys.stdout = open(os.devnull, "w")
    result = trace(request["code"], int(request.get("max_steps", DEFAULT_MAX_STEPS)), request.get("history") or [])
    json.dump(result, out, separators=(",", ":"))
    out.flush()


if __name__ == "__main__":
    main()
