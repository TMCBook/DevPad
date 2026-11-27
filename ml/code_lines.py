"""Made-up lines of code (Python, JavaScript, C-like, Swift) for synthetic training data.

The goal is variety of symbols, names and shapes that handwritten code contains, not programs that run.
"""
import random

NAMES = ("total count value index item items result data node left right head tail queue stack key name user list "
         "array map sum size width height temp prev next curr root graph path score limit start end flag text line "
         "num n i j k x y a b acc max_val min_val is_valid fn args res out buf").split()
TYPES = "int float double bool char str void String Int Bool".split()
METHODS = "append push pop get put add remove sort split join len size insert find update clear copy count".split()
STRINGS = ["hello", "error", "done", "ok", "name", "id", ", ", " ", "", "%d\\n", "not found"]

TEMPLATES = [
    # Python
    "{a} = {b} + {c}", "{a} += {n}", "{a} = []", "{a} = {{}}", "{a} = [{n}, {m}, {k}]", "{a}[{b}] = {c}",
    "for {a} in {b}:", "for {a} in range({n}):", "while {a} < {b}:", "if {a} == {n}:", "if {a} != None:",
    "elif {a} >= {n} and {b}:", "else:", "def {f}({a}, {b}):", "return {a}", "return {a} {op} {b}",
    "class {T}Node:", "self.{a} = {a}", "print({a})", "print(f\"{{{a}}}: {{{b}}}\")", "{a}.{meth}({b})",
    "import {a}", "from {a} import {b}", "{a} = {b}[{n}:{m}]", "# {a} {b} {c}", "{a} = {b} // {n}", "{a} = {b} ** 2",
    "try:", "except ValueError as e:", "lambda {a}: {a} * {n}", "assert {a} > {n}", "{a} = len({b}) - 1",
    # JavaScript / C-like / Swift
    "let {a} = {n};", "const {a} = ({b}) => {{", "var {a} = \"{s}\"", "if ({a} < {b}) {{", "}} else {{", "}}", "{{",
    "for (let i = 0; i < {a}; i++) {{", "while ({a} != null) {{", "{type} {a} = {n};", "{type} {f}({type} {a}) {{",
    "return {a};", "console.log({a});", "{a}->{b} = {c};", "{a}[i] += {b}[j];", "{a} = {b} ? {c} : {n};",
    "func {f}({a}: {type}) -> {type} {{", "guard let {a} = {b} else {{ return }}", "{a}.{meth}({b});",
    "#include <{a}.h>", "printf(\"%d\\n\", {a});", "{a} &= ~{n} | {b};", "if (!{a} || {b} <= {n}) {{",
    "struct {T} {{ {type} {a}; }};", "{a}++;", "{a} = {b} % {n};", "{a} <<= {n};", "x = {{\"{a}\": {n}}}",
]


def random_line(rng: random.Random) -> str:
    def name() -> str:
        base = rng.choice(NAMES)
        style = rng.random()
        if style < 0.1:
            return f"{base}_{rng.choice(NAMES)}"
        if style < 0.18:
            return base + rng.choice(NAMES).capitalize()
        return base

    return rng.choice(TEMPLATES).format(
        a=name(), b=name(), c=name(), f=name(), T=rng.choice(NAMES).capitalize(), type=rng.choice(TYPES),
        meth=rng.choice(METHODS), s=rng.choice(STRINGS), op=rng.choice(["+", "-", "*", "/", "and", "or", "=="]),
        n=rng.choice([0, 1, 2, rng.randint(3, 99), rng.randint(100, 9999)]), m=rng.randint(0, 99),
        k=rng.randint(0, 9))


def generate_lines(count: int, seed: int = 0, max_chars: int = 48) -> list[str]:
    rng = random.Random(seed)
    lines = []
    while len(lines) < count:
        line = random_line(rng)
        if len(line) <= max_chars:
            lines.append(line)
    return lines
