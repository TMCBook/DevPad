// Splits handwritten code into lines and works out each line's indentation. A port of ml/page_to_code.py: keep the
// two in step (test/ink_layout_test.dart checks the same cases).
import 'dart:math';

import '../api/models.dart';

const lineGap = 0.5; // a jump of half a tall letter between stroke middles starts a new line
const smallStroke = 0.4; // strokes under 0.4 letter heights are dots, commas and dashes
const sameIndent = 0.8; // line starts within 0.8 tall letters share an indent level

class Box {
  final double left, top, right, bottom;
  const Box(this.left, this.top, this.right, this.bottom);
  double get height => bottom - top;
  double get centerY => (top + bottom) / 2;
}

Box boxOf(InkStroke s) {
  final xs = s.points.map((p) => p.x), ys = s.points.map((p) => p.y);
  return Box(xs.reduce(min), ys.reduce(min), xs.reduce(max), ys.reduce(max));
}

/// Writing only: highlighter and eraser strokes, and strokes without points, are left out.
List<InkStroke> penStrokes(List<InkStroke> strokes) =>
    strokes.where((s) => s.tool == InkTool.pen && s.points.isNotEmpty).toList();

List<double> _heights(List<InkStroke> strokes) {
  final h = strokes.map((s) => boxOf(s).height).where((h) => h > 0).toList()..sort();
  return h.isEmpty ? [1.0] : h;
}

/// About a short letter like "a" (the median stroke height).
double letterHeight(List<InkStroke> strokes) {
  final h = _heights(strokes);
  final mid = h.length ~/ 2;
  final median = h.length.isOdd ? h[mid] : (h[mid - 1] + h[mid]) / 2;
  return max(median, 1.0);
}

/// About a tall letter like "d" (the 75th percentile). The unit for spacing.
double tallLetterHeight(List<InkStroke> strokes) {
  final h = _heights(strokes);
  return max(h[(0.75 * (h.length - 1)).toInt()], 1.0);
}

/// Strokes grouped into lines, top to bottom, each sorted left to right.
List<List<InkStroke>> splitLines(List<InkStroke> strokes) {
  final ink = penStrokes(strokes);
  if (ink.isEmpty) return [];
  final smallUnit = letterHeight(ink), gap = lineGap * tallLetterHeight(ink);
  final boxes = {for (final s in ink) s: boxOf(s)};
  double center(InkStroke s) => boxes[s]!.centerY;
  bool isSmall(InkStroke s) => boxes[s]!.height < smallStroke * smallUnit;

  var big = ink.where((s) => !isSmall(s)).toList()..sort((a, b) => center(a).compareTo(center(b)));
  var small = ink.where(isSmall).toList();
  if (big.isEmpty) {
    big = small..sort((a, b) => center(a).compareTo(center(b)));
    small = [];
  }
  final lines = <List<InkStroke>>[];
  for (final s in big) {
    if (lines.isNotEmpty && center(s) - center(lines.last.last) <= gap) {
      lines.last.add(s);
    } else {
      lines.add([s]);
    }
  }
  final middles = [for (final line in lines) line.map(center).reduce((a, b) => a + b) / line.length];
  for (final s in small) {
    var nearest = 0;
    for (var i = 1; i < lines.length; i++) {
      if ((middles[i] - center(s)).abs() < (middles[nearest] - center(s)).abs()) nearest = i;
    }
    lines[nearest].add(s);
  }
  for (final line in lines) {
    line.sort((a, b) => boxes[a]!.left.compareTo(boxes[b]!.left));
  }
  return lines;
}

/// Indent level of each line (0 = not indented). Never more than one deeper than the line above, as in Python.
List<int> indentLevels(List<List<InkStroke>> lines) {
  if (lines.isEmpty) return [];
  final unit = tallLetterHeight([for (final line in lines) ...line]);
  final starts = [for (final line in lines) line.map((s) => boxOf(s).left).reduce(min)];

  final groups = <List<double>>[];
  for (final x in [...starts]..sort()) {
    if (groups.isNotEmpty && x - groups.last.last <= sameIndent * unit) {
      groups.last.add(x);
    } else {
      groups.add([x]);
    }
  }
  final levels = <int>[];
  for (final x in starts) {
    var level = groups.indexWhere((g) => g.first <= x && x <= g.last);
    if (levels.isEmpty) {
      level = 0; // the first line can't be indented
    } else {
      level = min(level, levels.last + 1);
    }
    levels.add(level);
  }
  return levels;
}

/// Undoes spaced-out punctuation: "total ( nums ) :" becomes "total(nums):". Same rules as `tidy` in page_to_code.py.
String tidy(String text) {
  var s = text.trim().split(RegExp(r'\s+')).join(' ');
  s = s.replaceAllMapped(RegExp(r'\s+([)\]}:,.])'), (m) => m[1]!);
  s = s.replaceAllMapped(RegExp(r'([(\[{.])\s+'), (m) => m[1]!);
  s = s.replaceAllMapped(RegExp(r'(\w)\s+([(\[])'), (m) => '${m[1]}${m[2]}');
  s = s.replaceAll(RegExp(r',(?=\S)'), ', ');
  return s;
}

/// Puts read lines back together as code, four spaces per indent level.
String joinLines(List<String> texts, List<int> levels) =>
    [for (var i = 0; i < texts.length; i++) '${'    ' * levels[i]}${tidy(texts[i])}'].join('\n');
