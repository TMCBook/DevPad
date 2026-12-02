import 'package:flutter/material.dart';

/// The page background: blank, lined, grid or dotted.
class Paper extends StatelessWidget {
  final String template;
  const Paper({super.key, required this.template});

  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _PaperPainter(template), child: const SizedBox.expand());
}

class _PaperPainter extends CustomPainter {
  final String template;
  _PaperPainter(this.template);

  static const _spacing = 32.0;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final line = Paint()
      ..color = const Color(0xFFB8C8E0)
      ..strokeWidth = 1;
    switch (template) {
      case 'lined':
        for (var y = _spacing * 3; y < size.height; y += _spacing) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
        }
        canvas.drawLine(const Offset(72, 0), Offset(72, size.height), Paint()..color = const Color(0x66E57373)..strokeWidth = 1);
      case 'grid':
        line.color = const Color(0xFFDCE4F0);
        for (var y = _spacing; y < size.height; y += _spacing) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
        }
        for (var x = _spacing; x < size.width; x += _spacing) {
          canvas.drawLine(Offset(x, 0), Offset(x, size.height), line);
        }
      case 'dotted':
        final dot = Paint()..color = const Color(0xFFAAB6C8);
        for (var y = _spacing; y < size.height; y += _spacing) {
          for (var x = _spacing; x < size.width; x += _spacing) {
            canvas.drawCircle(Offset(x, y), 1.3, dot);
          }
        }
    }
  }

  @override
  bool shouldRepaint(_PaperPainter old) => old.template != template;
}
