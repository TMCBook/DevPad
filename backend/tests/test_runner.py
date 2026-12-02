"""The code runner: tracer.py on its own (fast, in this process) and run_code (a real subprocess)."""
from app.runner import run_code
from app.runner.tracer import Session, trace


def heap_object(step, value):
    assert value["kind"] == "ref"
    return step["heap"][str(value["id"])]


def var(pairs, name):
    return dict(pairs)[name]


def test_records_lines_calls_and_returns():
    result = trace("def double(x):\n    return x * 2\n\ny = double(21)\nprint(y)\n")
    assert result["error"] is None and result["stdout"] == "42\n"
    events = [(s["event"], s["line"]) for s in result["steps"]]
    assert events[:5] == [("line", 1), ("line", 4), ("call", 1), ("line", 2), ("return", 2)]
    returning = result["steps"][4]
    assert returning["stack"][0]["name"] == "double"
    assert var(returning["stack"][0]["vars"], "x") == {"kind": "prim", "repr": "21"}
    assert returning["stack"][0]["return"] == {"kind": "prim", "repr": "42"}
    last = result["steps"][-1]
    assert var(last["globals"], "y") == {"kind": "prim", "repr": "42"}


def test_shared_references_point_at_one_object():
    result = trace("a = [1, 2]\nb = a\nb.append(3)\nd = {'k': a}\n")
    last = result["steps"][-1]
    a, b = var(last["globals"], "a"), var(last["globals"], "b")
    assert a == b                                   # same id: the visualizer draws two arrows to one box
    assert heap_object(last, a) == {"type": "list", "items": [{"kind": "prim", "repr": str(n)} for n in (1, 2, 3)]}
    d = heap_object(last, var(last["globals"], "d"))
    assert d["entries"][0][1] == a


def test_ids_stay_the_same_across_steps():
    result = trace("a = []\na.append(1)\na.append(2)\n")
    ids = {var(s["globals"], "a")["id"] for s in result["steps"] if "a" in dict(s["globals"])}
    assert len(ids) == 1


def test_objects_classes_and_functions():
    code = ("class Node:\n    def __init__(self, v):\n        self.v = v\n        self.next = None\n\n"
            "n = Node(1)\nn.next = Node(2)\n")
    last = trace(code)["steps"][-1]
    node = heap_object(last, var(last["globals"], "n"))
    assert node["type"] == "instance" and node["class"] == "Node"
    assert var(node["attrs"], "v") == {"kind": "prim", "repr": "1"}
    assert heap_object(last, var(node["attrs"], "next"))["class"] == "Node"
    cls = heap_object(last, var(last["globals"], "Node"))
    assert cls["type"] == "class"
    assert heap_object(last, var(cls["attrs"], "__init__")) == {"type": "function", "name": "Node.__init__",
                                                                "params": ["self", "v"]}


def test_recursion_shows_one_frame_per_call():
    result = trace("def f(n):\n    if n == 0:\n        return 0\n    return f(n - 1)\n\nf(3)\n")
    deepest = max(result["steps"], key=lambda s: len(s["stack"]))
    assert [f["name"] for f in deepest["stack"]] == ["f"] * 4
    assert len({f["id"] for f in deepest["stack"]}) == 4


def test_errors_are_reported_with_their_line():
    result = trace("x = 1\ny = x / 0\n")
    assert result["error"] == {"type": "ZeroDivisionError", "message": "division by zero", "line": 2,
                               "block": result["block"]}
    assert any(s["event"] == "exception" for s in result["steps"])
    assert trace("x = (\n")["error"]["type"] == "SyntaxError"


def test_step_limit_stops_infinite_loops_even_inside_try():
    result = trace("try:\n    while True:\n        pass\nexcept Exception:\n    print('caught')\n", max_steps=50)
    assert result["truncated"] is True
    assert result["error"]["type"] == "StepLimit"
    assert len(result["steps"]) == 50
    assert result["stdout"] == ""


def test_input_is_disabled_and_output_is_capped():
    assert trace("input()")["error"]["type"] == "RuntimeError"
    result = trace("print('x' * 100000)")
    assert 0 < len(result["stdout"]) <= 20_000


def test_long_lists_are_shortened():
    last = trace("a = list(range(500))\n")["steps"][-1]
    obj = heap_object(last, var(last["globals"], "a"))
    assert len(obj["items"]) == 50 and obj["more"] == 450


def test_blocks_in_a_session_share_variables():
    session = Session()
    first = session.run("x = 5\nnums = [1, 2]\n", label="Block A")
    assert first["error"] is None
    second = session.run("nums.append(x)\nprint(x + 1)\n", label="Block B")
    assert second["error"] is None and second["stdout"] == "6\n"
    last = second["steps"][-1]
    assert var(last["globals"], "x") == {"kind": "prim", "repr": "5"}           # made by the earlier block
    assert len(heap_object(last, var(last["globals"], "nums"))["items"]) == 3
    assert second["block"] == "2" and second["blocks"] == {"2": {"label": "Block B", "code": "nums.append(x)\nprint(x + 1)\n"}}
    assert Session().run("print(x)")["error"]["type"] == "NameError"           # a new session is a restart


def test_calling_a_function_from_an_earlier_block_shows_that_blocks_code():
    session = Session()
    session.run("def double(n):\n    return n * 2\n", label="Block A")
    result = session.run("y = double(4)\n", label="Block B")
    assert result["error"] is None
    inside = [s for s in result["steps"] if s["stack"]]
    assert inside and all(s["block"] == "1" for s in inside)               # the function's lines are in block 1
    assert {s["line"] for s in inside} == {1, 2}
    assert result["blocks"]["1"] == {"label": "Block A", "code": "def double(n):\n    return n * 2\n"}
    assert result["steps"][0]["block"] == "2"


def test_errors_say_which_block_they_happened_in():
    session = Session()
    session.run("def broken():\n    return 1 / 0\n")
    result = session.run("x = 1\nbroken()\n")
    assert result["error"] == {"type": "ZeroDivisionError", "message": "division by zero", "line": 2, "block": "1"}
    assert "1" in result["blocks"]


def test_history_replays_earlier_blocks_without_recording_them():
    result = trace("print(total)\n", history=["total = 0", "for n in [1, 2, 3]:\n    total += n\nprint('hidden')", "1/0"])
    assert result["error"] is None
    assert result["stdout"] == "6\n"                                       # earlier output and errors aren't shown
    assert all(s["block"] == result["block"] for s in result["steps"])


def test_run_code_in_a_subprocess():
    result = run_code("import math\nprint(math.sqrt(16))\n")
    assert result["error"] is None and result["stdout"] == "4.0\n"
    assert heap_object(result["steps"][-1], var(result["steps"][-1]["globals"], "math")) == {
        "type": "module", "name": "math"}


def test_run_code_timeout_and_direct_writes():
    assert run_code("import time\ntime.sleep(5)\n", timeout=1)["error"]["type"] == "Timeout"
    # Writing straight to the process's stdout must not break the JSON answer.
    result = run_code("import os, sys\nos.write(1, b'junk')\nsys.__stdout__.write('junk')\nprint('ok')\n")
    assert result["error"] is None and result["stdout"] == "ok\n"
