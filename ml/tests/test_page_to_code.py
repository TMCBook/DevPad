"""Splitting a page into lines, indentation, and the recognition service. Standard library only (a fake reader
stands in for the model)."""
import json
import random
import sys
import threading
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from page_to_code import indent_levels, split_lines, strokes_to_code, tidy  # noqa: E402
from serve import make_handler                                      # noqa: E402

LETTER = 20        # letter height, in page units
LINE_GAP = 36      # distance between the middles of two lines
LETTER_WIDTH = 12


def letter(x, y, height=LETTER, tag=None):
    """One upright stroke standing in for a letter whose middle is at y."""
    return {"tool": "pen", "tag": tag, "points": [{"x": x, "y": y - height / 2}, {"x": x + 3, "y": y + height / 2}]}


def dot(x, y, tag=None):
    return {"tool": "pen", "tag": tag, "points": [{"x": x, "y": y}]}


def write_page(lines, *, jitter=0.0, seed=0):
    """lines: (indent_level, text). Each character becomes one stroke tagged with its line number."""
    rng = random.Random(seed)
    strokes = []
    for row, (level, text) in enumerate(lines):
        y = 50 + row * LINE_GAP
        x = 40 + level * 4 * LETTER_WIDTH + rng.uniform(-jitter, jitter)
        for ch in text:
            if ch != " ":
                strokes.append(letter(x, y + rng.uniform(-jitter, jitter), tag=row))
            x += LETTER_WIDTH
    return strokes


def fake_reader(lines):
    """Reports how many strokes each line has, so tests can check the grouping."""
    return [f"line with {len(line)} strokes" for line in lines]


PROGRAM = [
    (0, "def f(n):"),
    (1, "if n == 0:"),
    (2, "return 1"),
    (1, "return n * f(n - 1)"),
    (0, "print(f(5))"),
]


def test_strokes_are_grouped_into_lines_top_to_bottom():
    strokes = write_page(PROGRAM, jitter=4)
    random.Random(1).shuffle(strokes)                   # drawing order doesn't matter
    lines = split_lines(strokes)
    assert len(lines) == len(PROGRAM)
    for row, line in enumerate(lines):
        assert {s["tag"] for s in line} == {row}
        xs = [s["points"][0]["x"] for s in line]
        assert xs == sorted(xs)                         # left to right


def test_short_and_tall_letters_stay_on_one_line():
    # Like joined-up writing: short letters (height 8) and tall ones (height 24) share a baseline, so their middles
    # are 8 apart. Lines are 60 apart.
    strokes = []
    for row in range(4):
        baseline = 100 + row * 60
        for i in range(12):
            height = 24 if i % 3 == 0 else 8
            strokes.append(letter(30 + i * 10, baseline - height / 2, height=height, tag=row))
    lines = split_lines(strokes)
    assert [{s["tag"] for s in line} for line in lines] == [{0}, {1}, {2}, {3}]


def test_dots_and_commas_join_the_nearest_line():
    strokes = write_page([(0, "abc"), (0, "def")])
    strokes += [dot(200, 50 + 9, tag=0), dot(60, 50 + LINE_GAP - 14, tag=1)]   # a comma low on line 0, an i-dot on 1
    lines = split_lines(strokes)
    assert len(lines) == 2
    assert [s["tag"] for s in lines[0]].count(0) == 4
    assert [s["tag"] for s in lines[1]].count(1) == 4


def test_highlighter_and_empty_strokes_are_ignored():
    strokes = write_page([(0, "ab")])
    strokes += [{"tool": "highlighter", "points": [{"x": 0, "y": 500}, {"x": 300, "y": 520}]},
                {"tool": "pen", "points": []}]
    assert len(split_lines(strokes)) == 1
    assert split_lines([]) == []


def test_indentation_levels_follow_where_lines_start():
    lines = split_lines(write_page(PROGRAM, jitter=4))
    assert indent_levels(lines) == [0, 1, 2, 1, 0]


def test_indentation_never_jumps_two_levels():
    # The second line is written far to the right, but Python only allows one level deeper.
    lines = split_lines(write_page([(0, "if x:"), (3, "y = 1"), (0, "z = 2")]))
    assert indent_levels(lines) == [0, 1, 0]


def test_first_line_is_never_indented():
    lines = split_lines(write_page([(1, "x = 1"), (1, "y = 2")]))
    assert indent_levels(lines) == [0, 0]


def test_strokes_to_code_builds_indented_code():
    texts = iter(["def f(n):", "  if n == 0:", "return 1", "return n * f(n - 1)", "print(f(5))"])
    result = strokes_to_code(write_page(PROGRAM, jitter=3), lambda lines: [next(texts) for _ in lines])
    assert result["code"] == ("def f(n):\n    if n == 0:\n        return 1\n    return n * f(n - 1)\nprint(f(5))")
    assert [line["indent"] for line in result["lines"]] == [0, 1, 2, 1, 0]
    assert strokes_to_code([], fake_reader) == {"code": "", "lines": []}


@pytest.mark.parametrize("read, tidied", [
    ("def total ( nums ) :", "def total(nums):"),
    ("print (total ( [3 , 1,4] ) )", "print(total([3, 1, 4]))"),
    ("x = a [ 0 ] . upper ( )", "x = a[0].upper()"),
    ("  for n in nums :  ", "for n in nums:"),
    ("return s", "return s"),
])
def test_tidy_removes_spaced_out_punctuation(read, tidied):
    assert tidy(read) == tidied


@pytest.fixture
def service():
    server = ThreadingHTTPServer(("127.0.0.1", 0), make_handler(fake_reader, "fake"))
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    yield f"http://127.0.0.1:{server.server_address[1]}"
    server.shutdown()


def post(url, body):
    request = urllib.request.Request(url, data=json.dumps(body).encode(),
                                     headers={"Content-Type": "application/json"}, method="POST")
    try:
        with urllib.request.urlopen(request, timeout=5) as response:
            return response.status, json.loads(response.read())
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read())


def test_service_recognizes_a_page(service):
    status, body = post(f"{service}/recognize", {"strokes": write_page([(0, "if x:"), (1, "y")])})
    assert status == 200
    assert body["lines"] == [{"text": "line with 4 strokes", "indent": 0}, {"text": "line with 1 strokes", "indent": 1}]
    assert body["code"] == "line with 4 strokes\n    line with 1 strokes"


def test_service_rejects_bad_requests(service):
    assert post(f"{service}/recognize", {"nope": 1})[0] == 400
    assert post(f"{service}/recognize", {"strokes": [{"points": [{"x": 1}]}]})[0] == 422
    assert post(f"{service}/other", {})[0] == 404
    with urllib.request.urlopen(f"{service}/health", timeout=5) as response:
        assert json.loads(response.read()) == {"status": "ok", "model": "fake"}
