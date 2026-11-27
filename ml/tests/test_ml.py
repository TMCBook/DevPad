"""Tests for the data pipeline. They need only Pillow and pytest (no torch, no model download)."""
import json
import random
import sys
from pathlib import Path
from types import SimpleNamespace

import pytest
from PIL import Image, ImageFont

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from augment import augment                                     # noqa: E402
from code_lines import generate_lines                           # noqa: E402
from data import Sample, encode_label, load_image, read_manifest, split_by_writer, write_manifest  # noqa: E402
from prepare_data import prepare_iam, prepare_strokes           # noqa: E402
from render_strokes import MAX_WIDTH, strokes_to_image          # noqa: E402
from synth_data import collect_lines, generate, missing_glyphs  # noqa: E402


def stroke(*points, tool="pen", width=2.0):
    return {"tool": tool, "width": width, "points": [{"x": x, "y": y} for x, y in points]}


def darkest(image):
    return image.convert("L").getextrema()[0]


def test_render_has_fixed_height_and_dark_ink_on_white():
    image = strokes_to_image([stroke((100, 200), (400, 240))])
    assert image.mode == "RGB" and image.height == 128 and image.width > 128
    assert darkest(image) < 60 and image.getpixel((0, 0)) == (255, 255, 255)


def test_render_is_independent_of_position_on_the_page():
    a = strokes_to_image([stroke((0, 0), (200, 40))])
    b = strokes_to_image([stroke((500, 900), (700, 940))])
    assert a.tobytes() == b.tobytes()


def test_render_handles_dots_and_very_wide_lines():
    assert darkest(strokes_to_image([stroke((5, 5))])) < 128
    assert strokes_to_image([stroke((0, 0), (1_000_000, 1))]).width <= MAX_WIDTH


def test_render_skips_highlighter_and_rejects_empty_input():
    with pytest.raises(ValueError):
        strokes_to_image([stroke((0, 0), (9, 9), tool="highlighter")])
    with pytest.raises(ValueError):
        strokes_to_image([])


def test_manifest_round_trip_and_missing_image(tmp_path):
    Image.new("RGB", (10, 10), "white").save(tmp_path / "a.png")
    write_manifest(tmp_path / "m.csv", [("a.png", "x = [1, 2]", "ana"), ("a.png", "  ", "ana")])
    assert [(s.text, s.writer) for s in read_manifest(tmp_path / "m.csv")] == [("x = [1, 2]", "ana")]
    write_manifest(tmp_path / "bad.csv", [("nope.png", "y", "ana")])
    with pytest.raises(FileNotFoundError):
        read_manifest(tmp_path / "bad.csv")


@pytest.mark.parametrize("writers", [3, 4, 20])
def test_split_keeps_writers_apart_and_synthetic_in_train(writers):
    samples = [Sample("i", "t", f"w{w}") for w in range(writers) for _ in range(5)]
    samples += [Sample("i", "t", "font:Caveat")] * 7
    train, val, test = split_by_writer(samples, seed=1)
    groups = [{s.writer for s in part} for part in (train, val, test)]
    assert all(groups) and len(train) + len(val) + len(test) == len(samples)
    assert not (groups[0] & groups[1]) and not (groups[0] & groups[2]) and not (groups[1] & groups[2])
    assert "font:Caveat" in groups[0] and "font:Caveat" not in groups[1] | groups[2]
    assert any(not w.startswith("font:") for w in groups[0])


def test_split_needs_three_real_writers():
    with pytest.raises(ValueError):
        split_by_writer([Sample("i", "t", "a"), Sample("i", "t", "b"), Sample("i", "t", "font:x")])


def test_encode_label_drops_leading_bos_and_pads():
    def tokenizer(text, **_):
        return SimpleNamespace(input_ids=[0, 7, 8, 2])
    tokenizer.cls_token_id = 0
    assert encode_label(tokenizer, "hi", decoder_start_id=2, max_length=6) == [7, 8, 2, -100, -100, -100]


def test_transparent_image_becomes_white_paper():
    assert load_image(Image.new("RGBA", (4, 4), (0, 0, 0, 0))).getpixel((0, 0)) == (255, 255, 255)


def test_augment_keeps_ink():
    base = strokes_to_image([stroke((0, 0), (200, 40), (300, 10))])
    for seed in range(40):
        out = augment(base, random.Random(seed))
        assert out.mode == "RGB" and darkest(out) < 200


def test_prepare_iam(tmp_path):
    root = tmp_path / "iam"
    (root / "ascii").mkdir(parents=True)
    (root / "lines" / "a01" / "a01-000u").mkdir(parents=True)
    for name in ("a01-000u-00", "a01-000u-01"):
        Image.new("L", (20, 10), 255).save(root / "lines" / "a01" / "a01-000u" / f"{name}.png")
    (root / "ascii" / "forms.txt").write_text("#c\na01-000u 000 2 prt 7 5 52 36\n")
    (root / "ascii" / "lines.txt").write_text(
        "#c\na01-000u-00 ok 154 19 408 746 1661 89 A|MOVE|to|stop\n"
        "a01-000u-01 err 156 19 395 932 1850 105 bad|one\n")
    manifest = tmp_path / "out" / "manifest.csv"
    assert prepare_iam(root, manifest) == 1
    [sample] = read_manifest(manifest)
    assert (sample.text, sample.writer) == ("A MOVE to stop", "iam:000")


def test_prepare_strokes_skips_unlabeled(tmp_path):
    source = tmp_path / "json"
    source.mkdir()
    good = {"writer": "ana", "text": "print(x)", "strokes": [stroke((0, 0), (90, 30))]}
    (source / "good.json").write_text(json.dumps(good))
    (source / "unlabeled.json").write_text(json.dumps({**good, "text": ""}))
    manifest = tmp_path / "team" / "manifest.csv"
    assert prepare_strokes(source, manifest) == 1
    assert read_manifest(manifest)[0].text == "print(x)"


def test_generated_code_lines_are_short_printable_and_repeatable():
    lines = generate_lines(400, seed=3)
    assert lines == generate_lines(400, seed=3) != generate_lines(400, seed=4)
    assert all(0 < len(x) <= 48 and x.isascii() and x.isprintable() for x in lines)
    assert set("{}[]()=:;_<>\"#") <= set("".join(lines))


def test_synthetic_lines(tmp_path):
    fonts = [p for p in (Path("C:/Windows/Fonts/segoepr.ttf"), Path("C:/Windows/Fonts/arial.ttf"),
                         Path("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf")) if p.is_file()]
    if not fonts:
        pytest.skip("no system font available")
    text, font_dir = tmp_path / "src", tmp_path / "fonts"
    text.mkdir(), font_dir.mkdir()
    (text / "a.py").write_text("    total = total + value\nx\n" + "y" * 200 + "\n")
    (font_dir / fonts[0].name).write_bytes(fonts[0].read_bytes())
    assert collect_lines(text) == ["total = total + value"]
    assert generate(text, font_dir, tmp_path / "synth", count=3) == 3
    assert all(s.writer.startswith("font:") for s in read_manifest(tmp_path / "synth" / "manifest.csv"))
    assert generate(None, font_dir, tmp_path / "code", count=5) > 0     # generated code, no text files
    font = ImageFont.truetype(str(fonts[0]), 48)
    assert missing_glyphs(font, "abc{}") == set() and missing_glyphs(font, "\U000f0000") == {"\U000f0000"}
