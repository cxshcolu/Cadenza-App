import 'package:flutter/material.dart';

/// Crisp multi-color official Gmail M envelope logo rendered with CustomPainter.
class GmailLogo extends StatelessWidget {
  final double size;
  const GmailLogo({super.key, this.size = 22});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _GmailLogoPainter()),
    );
  }
}

class _GmailLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    // Scale 24x24 Gmail geometry into size
    final sx = w / 24.0;
    final sy = h / 24.0;
    canvas.save();
    canvas.scale(sx, sy);

    // Left vertical pillar — Google Blue (#4285F4)
    final bluePaint = Paint()..color = const Color(0xFF4285F4);
    final bluePath = Path()
      ..moveTo(2.0, 18.2)
      ..lineTo(2.0, 8.6)
      ..lineTo(6.2, 11.7)
      ..lineTo(6.2, 19.6)
      ..lineTo(3.4, 19.6)
      ..quadraticBezierTo(2.0, 19.6, 2.0, 18.2)
      ..close();
    canvas.drawPath(bluePath, bluePaint);

    // Right vertical pillar — Google Green (#34A853)
    final greenPaint = Paint()..color = const Color(0xFF34A853);
    final greenPath = Path()
      ..moveTo(22.0, 18.2)
      ..lineTo(22.0, 8.6)
      ..lineTo(17.8, 11.7)
      ..lineTo(17.8, 19.6)
      ..lineTo(20.6, 19.6)
      ..quadraticBezierTo(22.0, 19.6, 22.0, 18.2)
      ..close();
    canvas.drawPath(greenPath, greenPaint);

    // Center V — Gmail Red (#EA4335)
    final redPaint = Paint()..color = const Color(0xFFEA4335);
    final redPath = Path()
      ..moveTo(6.2, 11.7)
      ..lineTo(6.2, 6.2)
      ..lineTo(12.0, 10.55)
      ..lineTo(17.8, 6.2)
      ..lineTo(17.8, 11.7)
      ..lineTo(12.0, 16.05)
      ..close();
    canvas.drawPath(redPath, redPaint);

    // Top-left rounded shoulder — Dark Red (#C5221F)
    final darkRedPaint = Paint()..color = const Color(0xFFC5221F);
    final leftShoulder = Path()
      ..moveTo(2.0, 8.6)
      ..lineTo(2.0, 6.6)
      ..cubicTo(2.0, 4.7, 4.15, 3.6, 5.65, 4.75)
      ..lineTo(6.2, 5.15)
      ..lineTo(6.2, 11.7)
      ..close();
    canvas.drawPath(leftShoulder, darkRedPaint);

    // Top-right rounded shoulder — Google Yellow (#FBBC04)
    final yellowPaint = Paint()..color = const Color(0xFFFBBC04);
    final rightShoulder = Path()
      ..moveTo(22.0, 8.6)
      ..lineTo(22.0, 6.6)
      ..cubicTo(22.0, 4.7, 19.85, 3.6, 18.35, 4.75)
      ..lineTo(17.8, 5.15)
      ..lineTo(17.8, 11.7)
      ..close();
    canvas.drawPath(rightShoulder, yellowPaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
