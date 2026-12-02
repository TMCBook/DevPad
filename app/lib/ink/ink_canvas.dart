import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../api/models.dart';

/// The pen settings the toolbar picks.
class InkSettings {
  final InkTool tool;
  final Color color;
  final double width;
  /// Only a stylus (Apple Pencil) draws; fingers are left for scrolling and buttons.
  final bool stylusOnly;

  const InkSettings({this.tool = InkTool.pen, this.color = Colors.black, this.width = 2.5, this.stylusOnly = false});

  InkSettings copyWith({InkTool? tool, Color? color, double? width, bool? stylusOnly}) => InkSettings(
      tool: tool ?? this.tool, color: color ?? this.color, width: width ?? this.width, stylusOnly: stylusOnly ?? this.stylusOnly);
}

/// A surface you draw on. Strokes are in the widget's own coordinates (the parent scales the page, and pointer
/// positions arrive already unscaled). Calls [onChanged] with the new list after each stroke or erase.
class InkCanvas extends StatefulWidget {
  final List<InkStroke> strokes;
  final InkSettings settings;
  final ValueChanged<List<InkStroke>> onChanged;

  const InkCanvas({super.key, required this.strokes, required this.settings, required this.onChanged});

  @override
  State<InkCanvas> createState() => _InkCanvasState();
}

class _InkCanvasState extends State<InkCanvas> {
  List<InkPoint>? _current;
  int? _pointer;
  DateTime _started = DateTime.now();
  final _erased = <String>{};

  bool _accepts(PointerEvent e) {
    if (e.kind == PointerDeviceKind.stylus || e.kind == PointerDeviceKind.invertedStylus) return true;
    if (widget.settings.stylusOnly) return false;
    return e.kind == PointerDeviceKind.mouse ? e.buttons == kPrimaryButton : true;
  }

  bool get _erasing => widget.settings.tool == InkTool.eraser;

  void _down(PointerDownEvent e) {
    if (_pointer != null || !_accepts(e)) return;
    _pointer = e.pointer;
    _started = DateTime.now();
    if (_erasing || e.kind == PointerDeviceKind.invertedStylus) {
      _erased.clear();
      _eraseAt(e.localPosition);
    } else {
      setState(() => _current = [_point(e)]);
    }
  }

  void _move(PointerMoveEvent e) {
    if (e.pointer != _pointer) return;
    if (_current == null) {
      _eraseAt(e.localPosition);
    } else {
      setState(() => _current!.add(_point(e)));
    }
  }

  void _up(PointerEvent e) {
    if (e.pointer != _pointer) return;
    _pointer = null;
    final points = _current;
    _current = null;
    if (points != null && points.isNotEmpty) {
      final s = widget.settings;
      widget.onChanged([
        ...widget.strokes,
        InkStroke(points: points, tool: s.tool, color: colorToHex(s.color), width: s.width),
      ]);
    } else if (_erased.isNotEmpty) {
      _erased.clear();
    }
    setState(() {});
  }

  InkPoint _point(PointerEvent e) {
    // A mouse or finger reports no pressure; treat it as a medium press.
    final hasPressure = e.kind == PointerDeviceKind.stylus && e.pressureMax > e.pressureMin;
    final pressure = hasPressure ? ((e.pressure - e.pressureMin) / (e.pressureMax - e.pressureMin)).clamp(0.0, 1.0) : 0.5;
    return InkPoint(e.localPosition.dx, e.localPosition.dy,
        t: DateTime.now().difference(_started).inMicroseconds / 1e6, pressure: pressure);
  }

  /// Removes whole strokes the eraser touches.
  void _eraseAt(Offset at) {
    const reach = 10.0;
    final keep = <InkStroke>[];
    var changed = false;
    for (final s in widget.strokes) {
      final hit = s.points.any((p) => (Offset(p.x, p.y) - at).distance <= reach + s.width / 2);
      if (hit) {
        changed = true;
        _erased.add(s.id);
      } else {
        keep.add(s);
      }
    }
    if (changed) widget.onChanged(keep);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _down,
      onPointerMove: _move,
      onPointerUp: _up,
      onPointerCancel: _up,
      child: CustomPaint(
        painter: InkPainter(widget.strokes, current: _current, currentSettings: widget.settings),
        size: Size.infinite,
      ),
    );
  }
}

/// Draws strokes. Also used for page thumbnails.
class InkPainter extends CustomPainter {
  final List<InkStroke> strokes;
  final List<InkPoint>? current;
  final InkSettings? currentSettings;

  InkPainter(this.strokes, {this.current, this.currentSettings});

  @override
  void paint(Canvas canvas, Size size) {
    for (final s in strokes) {
      paintStroke(canvas, s.points, s.tool, colorFromHex(s.color), s.width);
    }
    final c = current, settings = currentSettings;
    if (c != null && settings != null) paintStroke(canvas, c, settings.tool, settings.color, settings.width);
  }

  static void paintStroke(Canvas canvas, List<InkPoint> points, InkTool tool, Color color, double width) {
    if (points.isEmpty || tool == InkTool.eraser) return;
    final highlighter = tool == InkTool.highlighter;
    final paint = Paint()
      ..color = highlighter ? color.withValues(alpha: 0.35) : color
      ..strokeCap = highlighter ? StrokeCap.square : StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true;
    if (points.length == 1) {
      paint.style = PaintingStyle.fill;
      canvas.drawCircle(Offset(points.first.x, points.first.y), width / 2, paint);
      return;
    }
    if (highlighter) {
      // One path, so overlapping parts don't get darker.
      final path = Path()..moveTo(points.first.x, points.first.y);
      for (final p in points.skip(1)) {
        path.lineTo(p.x, p.y);
      }
      canvas.drawPath(path, paint..strokeWidth = width * 4);
      return;
    }
    // A pen gets thicker with pressure: draw each piece at its own width.
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1], b = points[i];
      paint.strokeWidth = width * (0.6 + 0.8 * ((a.pressure + b.pressure) / 2));
      canvas.drawLine(Offset(a.x, a.y), Offset(b.x, b.y), paint);
    }
  }

  @override
  bool shouldRepaint(InkPainter old) => true;
}

String colorToHex(Color c) {
  String byte(double v) => (v * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0').toUpperCase();
  final rgb = '#${byte(c.r)}${byte(c.g)}${byte(c.b)}';
  return c.a >= 0.999 ? rgb : '$rgb${byte(c.a)}';
}

Color colorFromHex(String hex) {
  final digits = hex.startsWith('#') ? hex.substring(1) : hex;
  final value = int.tryParse(digits, radix: 16);
  if (value == null || (digits.length != 6 && digits.length != 8)) return Colors.black;
  return digits.length == 6 ? Color(0xFF000000 | value) : Color(((value & 0xFF) << 24) | (value >> 8));
}
