"""Turn a page of handwritten code (DevPad strokes) into code text: split it into lines, read each line, and work
out the indentation from where each line starts.

    lines = split_lines(strokes)                 # [[stroke, ...], ...], top to bottom
    result = strokes_to_code(strokes, reader)    # {"code": "...", "lines": [{"text": ..., "indent": ...}]}

`reader` reads a batch of lines: it takes a list of lines (each a list of strokes) and returns one string per line.
serve.py passes one that renders each line with render_strokes.py and reads it with TrOCR; tests pass a fake.
Standard library only.
"""
from statistics import median
from typing import Callable

INDENT = "    "
# A stroke joins a line when its middle is within this many "letter heights" of the line's middle.
SAME_LINE = 0.6
# Strokes shorter than this share of a letter height (dots, commas, dashes) are placed after the lines are found.
SMALL = 0.4
# Line starts closer together than this many letter heights count as the same indentation level.
SAME_INDENT = 0.8

Reader = Callable[[list[list[dict]]], list[str]]


def _box(stroke: dict) -> tuple[float, float, float, float]:
    xs = [p["x"] for p in stroke["points"]]
    ys = [p["y"] for p in stroke["points"]]
    return min(xs), min(ys), max(xs), max(ys)


def pen_strokes(strokes: list[dict]) -> list[dict]:
    """Writing only: highlighter and eraser strokes, and strokes without points, are left out."""
    return [s for s in strokes if s.get("tool", "pen") == "pen" and s.get("points")]


def letter_height(strokes: list[dict]) -> float:
    """A typical stroke height on this page, used as the unit for every distance here."""
    heights = [_box(s)[3] - _box(s)[1] for s in strokes]
    tall = [h for h in heights if h > 0] or [1.0]
    return max(median(tall), 1.0)


class _Line:
    def __init__(self):
        self.strokes: list[dict] = []
        self.centers: list[float] = []

    @property
    def center(self) -> float:
        return sum(self.centers) / len(self.centers)

    def add(self, stroke: dict, center: float):
        self.strokes.append(stroke)
        self.centers.append(center)


def split_lines(strokes: list[dict]) -> list[list[dict]]:
    """Group strokes into lines of writing, top to bottom, each sorted left to right."""
    ink = pen_strokes(strokes)
    if not ink:
        return []
    unit = letter_height(ink)
    boxes = {id(s): _box(s) for s in ink}
    center = {id(s): (boxes[id(s)][1] + boxes[id(s)][3]) / 2 for s in ink}
    is_small = {id(s): (boxes[id(s)][3] - boxes[id(s)][1]) < SMALL * unit for s in ink}

    lines: list[_Line] = []
    big = sorted((s for s in ink if not is_small[id(s)]), key=lambda s: center[id(s)])
    small = [s for s in ink if is_small[id(s)]]
    if not big:                      # nothing but dots and dashes: group them the same way
        big, small = sorted(small, key=lambda s: center[id(s)]), []
    for s in big:
        nearest = min(lines, key=lambda line: abs(line.center - center[id(s)]), default=None)
        if nearest is not None and abs(nearest.center - center[id(s)]) <= SAME_LINE * unit:
            nearest.add(s, center[id(s)])
        else:
            line = _Line()
            line.add(s, center[id(s)])
            lines.append(line)
    for s in small:                  # a dot or comma belongs to the closest line, without moving that line
        min(lines, key=lambda line: abs(line.center - center[id(s)])).strokes.append(s)

    lines.sort(key=lambda line: line.center)
    return [sorted(line.strokes, key=lambda s: boxes[id(s)][0]) for line in lines]


def indent_levels(lines: list[list[dict]], unit: float | None = None) -> list[int]:
    """Indentation level of each line (0 = not indented), from where each line starts.

    Starts within SAME_INDENT letter heights of each other share a level, so the writer doesn't need to line them up
    exactly. A line is never more than one level deeper than the line above it, as in Python."""
    if not lines:
        return []
    unit = unit or letter_height([s for line in lines for s in line])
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


def strokes_to_code(strokes: list[dict], reader: Reader) -> dict:
    """Read a page of handwritten code. Returns {"code": str, "lines": [{"text": str, "indent": int}]}."""
    lines = split_lines(strokes)
    if not lines:
        return {"code": "", "lines": []}
    texts = reader(lines)
    if len(texts) != len(lines):
        raise ValueError("The reader must return one text per line")
    levels = indent_levels(lines)
    result = [{"text": text.strip(), "indent": level} for text, level in zip(texts, levels)]
    code = "\n".join(INDENT * line["indent"] + line["text"] for line in result)
    return {"code": code, "lines": result}
