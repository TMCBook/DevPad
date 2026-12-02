"""Turn a page of handwritten code (DevPad strokes) into code text: split it into lines, read each line, and work
out the indentation from where each line starts.

    lines = split_lines(strokes)                 # [[stroke, ...], ...], top to bottom
    result = strokes_to_code(strokes, reader)    # {"code": "...", "lines": [{"text": ..., "indent": ...}]}

`reader` reads a batch of lines: it takes a list of lines (each a list of strokes) and returns one string per line.
serve.py passes one that renders each line with render_strokes.py and reads it with TrOCR; tests pass a fake.
Standard library only.
"""
import re
from statistics import median
from typing import Callable

INDENT = "    "
# Two strokes (sorted by height on the page) start a new line when their middles are more than this many "tall
# letter heights" apart. Within a line, middles sit close together, even in joined-up writing where short letters
# (a, s, n) and tall ones (l, d, brackets) have different middles.
LINE_GAP = 0.5
# Strokes shorter than this share of a typical stroke (dots, commas, dashes) are placed after the lines are found.
SMALL = 0.4
# Line starts closer together than this many tall letter heights count as the same indentation level.
SAME_INDENT = 0.8

Reader = Callable[[list[list[dict]]], list[str]]


def _box(stroke: dict) -> tuple[float, float, float, float]:
    xs = [p["x"] for p in stroke["points"]]
    ys = [p["y"] for p in stroke["points"]]
    return min(xs), min(ys), max(xs), max(ys)


def pen_strokes(strokes: list[dict]) -> list[dict]:
    """Writing only: highlighter and eraser strokes, and strokes without points, are left out."""
    return [s for s in strokes if s.get("tool", "pen") == "pen" and s.get("points")]


def _heights(strokes: list[dict]) -> list[float]:
    heights = [_box(s)[3] - _box(s)[1] for s in strokes]
    return sorted(h for h in heights if h > 0) or [1.0]


def letter_height(strokes: list[dict]) -> float:
    """A typical stroke height (about a short letter like "a"). Used to tell dots and dashes from letters."""
    return max(median(_heights(strokes)), 1.0)


def tall_letter_height(strokes: list[dict]) -> float:
    """About the height of a tall letter like "d" (the 75th percentile of stroke heights). The unit for spacing."""
    heights = _heights(strokes)
    return max(heights[int(0.75 * (len(heights) - 1))], 1.0)


def split_lines(strokes: list[dict]) -> list[list[dict]]:
    """Group strokes into lines of writing, top to bottom, each sorted left to right."""
    ink = pen_strokes(strokes)
    if not ink:
        return []
    small_unit, gap = letter_height(ink), LINE_GAP * tall_letter_height(ink)
    boxes = {id(s): _box(s) for s in ink}
    center = {id(s): (boxes[id(s)][1] + boxes[id(s)][3]) / 2 for s in ink}
    is_small = {id(s): (boxes[id(s)][3] - boxes[id(s)][1]) < SMALL * small_unit for s in ink}

    big = sorted((s for s in ink if not is_small[id(s)]), key=lambda s: center[id(s)])
    small = [s for s in ink if is_small[id(s)]]
    if not big:                      # nothing but dots and dashes: group them the same way
        big, small = sorted(small, key=lambda s: center[id(s)]), []
    lines: list[list[dict]] = []
    for s in big:                    # a big jump between neighbouring middles starts a new line
        if lines and center[id(s)] - center[id(lines[-1][-1])] <= gap:
            lines[-1].append(s)
        else:
            lines.append([s])
    middles = [sum(center[id(s)] for s in line) / len(line) for line in lines]
    for s in small:                  # a dot or comma belongs to the line whose middle is closest
        nearest = min(range(len(lines)), key=lambda i: abs(middles[i] - center[id(s)]))
        lines[nearest].append(s)

    return [sorted(line, key=lambda s: boxes[id(s)][0]) for line in lines]


def indent_levels(lines: list[list[dict]], unit: float | None = None) -> list[int]:
    """Indentation level of each line (0 = not indented), from where each line starts.

    Starts within SAME_INDENT letter heights of each other share a level, so the writer doesn't need to line them up
    exactly. A line is never more than one level deeper than the line above it, as in Python."""
    if not lines:
        return []
    unit = unit or tall_letter_height([s for line in lines for s in line])
    starts = [min(_box(s)[0] for s in line) for line in lines]

    level_starts: list[list[float]] = []      # groups of nearby start positions, left to right
    for x in sorted(starts):
        if level_starts and x - level_starts[-1][-1] <= SAME_INDENT * unit:
            level_starts[-1].append(x)
        else:
            level_starts.append([x])

    def level_of(x: float) -> int:
        return next(i for i, group in enumerate(level_starts) if group[0] <= x <= group[-1])

    levels = []
    for x in starts:
        level = level_of(x)
        if levels:
            level = min(level, levels[-1] + 1)
        elif level > 0:
            level = 0                          # the first line can't be indented
        levels.append(level)
    return levels


_SPACE_BEFORE = re.compile(r"\s+([)\]}:,.])")     # "f ( x ) :"  ->  "f ( x):"
_SPACE_AFTER = re.compile(r"([(\[{.])\s+")        # "f ( x"      ->  "f (x"
_CALL = re.compile(r"(\w)\s+([(\[])")             # "f (x" / "a [0]"  ->  "f(x" / "a[0]"
_COMMA = re.compile(r",(?=\S)")                   # "1,2"        ->  "1, 2"


def tidy(text: str) -> str:
    """Undo the model's habit (from its English training text) of spacing out punctuation: "total ( nums ) :" becomes
    "total(nums):". Python means the same either way, but it reads like normal code. It can also change spacing inside
    strings, so the user should still check the result."""
    text = " ".join(text.split())
    for pattern, replacement in ((_SPACE_BEFORE, r"\1"), (_SPACE_AFTER, r"\1"), (_CALL, r"\1\2"), (_COMMA, ", ")):
        text = pattern.sub(replacement, text)
    return text


def strokes_to_code(strokes: list[dict], reader: Reader) -> dict:
    """Read a page of handwritten code. Returns {"code": str, "lines": [{"text": str, "indent": int}]}."""
    lines = split_lines(strokes)
    if not lines:
        return {"code": "", "lines": []}
    texts = reader(lines)
    if len(texts) != len(lines):
        raise ValueError("The reader must return one text per line")
    levels = indent_levels(lines)
    result = [{"text": tidy(text), "indent": level} for text, level in zip(texts, levels)]
    code = "\n".join(INDENT * line["indent"] + line["text"] for line in result)
    return {"code": code, "lines": result}
