// The same cases as ml/tests/test_page_to_code.py, so the app splits lines and indents like the server does.
import 'dart:math';

import 'package:devpad/api/models.dart';
import 'package:devpad/handwriting/ink_layout.dart';
import 'package:flutter_test/flutter_test.dart';

const letterHeight = 20.0, lineGapPx = 36.0, letterWidth = 12.0;

/// One upright stroke standing in for a letter whose middle is at y. The id records its line.
InkStroke letter(double x, double y, {double height = letterHeight, required int row}) =>
    InkStroke(id: 'row$row-${x.toStringAsFixed(1)}-${y.toStringAsFixed(1)}', points: [
      InkPoint(x, y - height / 2),
      InkPoint(x + 3, y + height / 2),
    ]);

InkStroke dot(double x, double y, {required int row}) => InkStroke(id: 'row$row-dot-$x', points: [InkPoint(x, y)]);

int rowOf(InkStroke s) => int.parse(s.id.substring(3, s.id.indexOf('-')));

List<InkStroke> writePage(List<(int, String)> lines, {double jitter = 0, int seed = 0}) {
  final rng = Random(seed);
  double wobble() => (rng.nextDouble() * 2 - 1) * jitter;
  final strokes = <InkStroke>[];
  for (final (row, (level, text)) in lines.indexed) {
    final y = 50 + row * lineGapPx;
    var x = 40 + level * 4 * letterWidth + wobble();
    for (final ch in text.split('')) {
      if (ch != ' ') strokes.add(letter(x, y + wobble(), row: row));
      x += letterWidth;
    }
  }
  return strokes;
}

const program = [
  (0, 'def f(n):'),
  (1, 'if n == 0:'),
  (2, 'return 1'),
  (1, 'return n * f(n - 1)'),
  (0, 'print(f(5))'),
];

void main() {
  test('strokes are grouped into lines, top to bottom, left to right', () {
    final strokes = writePage(program, jitter: 4)..shuffle(Random(1));
    final lines = splitLines(strokes);
    expect(lines.length, program.length);
    for (final (row, line) in lines.indexed) {
      expect(line.map(rowOf).toSet(), {row});
      final xs = [for (final s in line) s.points.first.x];
      expect(xs, [...xs]..sort());
    }
  });

  test('short and tall letters on one baseline stay on one line', () {
    final strokes = <InkStroke>[];
    for (var row = 0; row < 4; row++) {
      final baseline = 100.0 + row * 60;
      for (var i = 0; i < 12; i++) {
        final height = i % 3 == 0 ? 24.0 : 8.0;
        strokes.add(letter(30.0 + i * 10, baseline - height / 2, height: height, row: row));
      }
    }
    final lines = splitLines(strokes);
    expect(lines.length, 4);
    for (final (row, line) in lines.indexed) {
      expect(line.map(rowOf).toSet(), {row});
    }
  });

  test('dots join the nearest line', () {
    final strokes = [...writePage(program.sublist(0, 2)), dot(60, 52, row: 0), dot(110, 85, row: 1)];
    final lines = splitLines(strokes);
    expect(lines.length, 2);
    expect(lines[0].map(rowOf).toSet(), {0});
    expect(lines[1].map(rowOf).toSet(), {1});
  });

  test('indent levels follow where lines start', () {
    expect(indentLevels(splitLines(writePage(program, jitter: 4))), [0, 1, 2, 1, 0]);
  });

  test('a line is never more than one level deeper than the one above, and the first is never indented', () {
    expect(indentLevels(splitLines(writePage([(1, 'x = 1'), (3, 'y = 2'), (0, 'z')]))), [0, 1, 0]);
  });

  test('highlighter strokes are ignored and empty ink gives no lines', () {
    expect(splitLines([]), isEmpty);
    final marker = InkStroke(points: [const InkPoint(0, 0), const InkPoint(50, 0)], tool: InkTool.highlighter);
    expect(splitLines([marker]), isEmpty);
  });

  test('tidy undoes spaced-out punctuation', () {
    expect(tidy('def total ( nums ) :'), 'def total(nums):');
    expect(tidy('print ( a [ 0 ] , b )'), 'print(a[0], b)');
    expect(tidy('x = f(1,2)'), 'x = f(1, 2)');
    expect(tidy('  a   =  1 '), 'a = 1');
  });

  test('joinLines indents with four spaces', () {
    expect(joinLines(['if x :', 'y = 1'], [0, 1]), 'if x:\n    y = 1');
  });
}
