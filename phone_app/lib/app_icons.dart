import 'package:flutter/material.dart';

enum AppSymbol { bluetooth, mask }

/// Small, consistent stroke icons without glow or decorative details.
class AppGlyph extends StatelessWidget {
  const AppGlyph(
    this.symbol, {
    super.key,
    this.size = 24,
    this.color = const Color(0xFF202020),
  });
  final AppSymbol symbol;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(painter: _GlyphPainter(symbol, color)),
  );
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.symbol, this.color);
  final AppSymbol symbol;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (symbol == AppSymbol.bluetooth) {
      canvas.drawPath(
        Path()
          ..moveTo(7, 7)
          ..lineTo(17, 16)
          ..lineTo(12, 21)
          ..lineTo(12, 3)
          ..lineTo(17, 8)
          ..lineTo(7, 17),
        paint,
      );
    } else {
      canvas.drawPath(
        Path()
          ..moveTo(5, 8)
          ..quadraticBezierTo(12, 5, 19, 8)
          ..lineTo(18, 15)
          ..quadraticBezierTo(12, 21, 6, 15)
          ..close(),
        paint,
      );
      canvas.drawPath(
        Path()
          ..moveTo(5, 9)
          ..cubicTo(0, 7, 0, 15, 6, 14)
          ..moveTo(19, 9)
          ..cubicTo(24, 7, 24, 15, 18, 14),
        paint,
      );
      canvas.drawLine(const Offset(9, 11), const Offset(15, 11), paint);
      canvas.drawLine(const Offset(9, 14), const Offset(15, 14), paint);
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter oldDelegate) =>
      symbol != oldDelegate.symbol || color != oldDelegate.color;
}
