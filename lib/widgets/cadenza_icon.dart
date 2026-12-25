import 'package:flutter/material.dart';
import 'cadenza_mark.dart';

enum CadenzaIcons {
  home,
  homeFilled,
  search,
  searchFilled,
  library,
  libraryFilled,
  chart,
  cadenza,
  lyrics,
  queue,
  discord,
  google,
  spotify,
  sparkles,
  share,
  more,
}

class CadenzaIcon extends StatelessWidget {
  final CadenzaIcons icon;
  final double size;
  final Color? color;

  const CadenzaIcon(
    this.icon, {
    super.key,
    this.size = 22.0,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final c = color ?? IconTheme.of(context).color ?? Colors.white;
    if (icon == CadenzaIcons.cadenza) {
      return CadenzaMark.mono(size: size, color: c);
    }
    return CustomPaint(
      size: Size.square(size),
      painter: _CadenzaIconPainter(icon, c),
    );
  }
}

class _CadenzaIconPainter extends CustomPainter {
  final CadenzaIcons icon;
  final Color color;

  const _CadenzaIconPainter(this.icon, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24.0, size.height / 24.0);

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    switch (icon) {
      case CadenzaIcons.home:
        final p = Path()
          ..moveTo(4, 10.5)
          ..lineTo(12, 4)
          ..lineTo(20, 10.5)
          ..lineTo(20, 19)
          ..quadraticBezierTo(20, 21, 18, 21)
          ..lineTo(6, 21)
          ..quadraticBezierTo(4, 21, 4, 19)
          ..close();
        canvas.drawPath(p, stroke);
        canvas.drawLine(const Offset(9.5, 16.5), const Offset(14.5, 16.5), stroke);
        break;

      case CadenzaIcons.homeFilled:
        final outer = Path()
          ..moveTo(10.75, 3.74)
          ..cubicTo(11.48, 3.15, 12.52, 3.15, 13.25, 3.74)
          ..lineTo(20.25, 9.4)
          ..cubicTo(20.72, 9.78, 21, 10.35, 21, 10.96)
          ..lineTo(21, 19)
          ..cubicTo(21, 20.66, 19.66, 22, 18, 22)
          ..lineTo(6, 22)
          ..cubicTo(4.34, 22, 3, 20.66, 3, 19)
          ..lineTo(3, 10.96)
          ..cubicTo(3, 10.35, 3.28, 9.78, 3.75, 9.4)
          ..close();
        final bar = Path()
          ..addRRect(RRect.fromRectAndRadius(
            const Rect.fromLTRB(8.75, 15.75, 15.25, 17.25),
            const Radius.circular(0.75),
          ));
        final combined = Path.combine(PathOperation.difference, outer, bar);
        canvas.drawPath(combined, fill);
        break;

      case CadenzaIcons.search:
        canvas.drawCircle(const Offset(10.8, 10.8), 6.8, stroke..strokeWidth = 1.95);
        canvas.drawLine(const Offset(16, 16), const Offset(20.5, 20.5), stroke..strokeWidth = 2.1);
        break;

      case CadenzaIcons.searchFilled:
        canvas.drawCircle(const Offset(10.8, 10.8), 6.8, stroke..strokeWidth = 2.5);
        canvas.drawLine(const Offset(16, 16), const Offset(20.5, 20.5), stroke..strokeWidth = 2.7);
        break;

      case CadenzaIcons.library:
        stroke.strokeWidth = 1.85;
        canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(3.5, 4, 4.5, 16), const Radius.circular(1.5)), stroke);
        canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(10.2, 4, 4.5, 16), const Radius.circular(1.5)), stroke);
        canvas.drawLine(const Offset(16.8, 5.2), const Offset(20.5, 19.2), stroke..strokeWidth = 1.95);
        break;

      case CadenzaIcons.libraryFilled:
        canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(3.2, 3.5, 5, 17), const Radius.circular(1.8)), fill);
        canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(9.8, 3.5, 5, 17), const Radius.circular(1.8)), fill);
        canvas.drawLine(const Offset(17.2, 4.8), const Offset(20.8, 19.2), stroke..strokeWidth = 2.6);
        break;

      case CadenzaIcons.chart:
        stroke.strokeWidth = 1.85;
        canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(4, 13, 3.5, 7), const Radius.circular(1.4)), stroke);
        canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(10.25, 8, 3.5, 12), const Radius.circular(1.4)), stroke);
        canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(16.5, 4, 3.5, 16), const Radius.circular(1.4)), stroke);
        break;

      case CadenzaIcons.lyrics:
        stroke.strokeWidth = 2.0;
        final bubble = Path()
          ..moveTo(5, 3)
          ..lineTo(19, 3)
          ..quadraticBezierTo(21, 3, 21, 5)
          ..lineTo(21, 15)
          ..quadraticBezierTo(21, 17, 19, 17)
          ..lineTo(7, 17)
          ..lineTo(3, 21)
          ..lineTo(3, 5)
          ..quadraticBezierTo(3, 3, 5, 3)
          ..close();
        canvas.drawPath(bubble, stroke);
        canvas.drawLine(const Offset(8, 8.5), const Offset(16, 8.5), stroke);
        canvas.drawLine(const Offset(8, 12.5), const Offset(13, 12.5), stroke);
        break;

      case CadenzaIcons.queue:
        stroke.strokeWidth = 2.0;
        canvas.drawLine(const Offset(8, 6), const Offset(21, 6), stroke);
        canvas.drawLine(const Offset(8, 12), const Offset(21, 12), stroke);
        canvas.drawLine(const Offset(8, 18), const Offset(21, 18), stroke);
        canvas.drawCircle(const Offset(4, 6), 1.15, fill);
        canvas.drawCircle(const Offset(4, 12), 1.15, fill);
        canvas.drawCircle(const Offset(4, 18), 1.15, fill);
        break;

      case CadenzaIcons.discord:
        // Exact Discord Clyde silhouette from discord.svg
        final body = Path()
          ..moveTo(19.27, 5.33)
          ..cubicTo(17.94, 4.71, 16.5, 4.26, 15.0, 4.0)
          ..lineTo(14.4, 5.12)
          ..cubicTo(12.8, 4.88, 11.2, 4.88, 9.6, 5.12)
          ..lineTo(9.0, 4.0)
          ..cubicTo(7.5, 4.26, 6.06, 4.71, 4.73, 5.33)
          ..cubicTo(2.01, 9.4, 1.26, 13.36, 1.63, 17.28)
          ..cubicTo(3.43, 18.6, 5.16, 19.4, 6.87, 19.93)
          ..lineTo(7.98, 18.12)
          ..cubicTo(7.4, 17.9, 6.86, 17.64, 6.33, 17.34)
          ..lineTo(6.72, 17.04)
          ..cubicTo(10.16, 18.61, 13.87, 18.61, 17.28, 17.04)
          ..lineTo(17.67, 17.34)
          ..cubicTo(17.14, 17.64, 16.6, 17.9, 16.02, 18.12)
          ..lineTo(17.13, 19.93)
          ..cubicTo(18.85, 19.4, 20.58, 18.6, 22.38, 17.28)
          ..cubicTo(22.82, 12.75, 21.65, 8.82, 19.27, 5.33)
          ..close();
        final leftEye = Path()
          ..addOval(Rect.fromCenter(center: const Offset(8.52, 12.8), width: 3.7, height: 4.1));
        final rightEye = Path()
          ..addOval(Rect.fromCenter(center: const Offset(15.49, 12.8), width: 3.7, height: 4.1));
        final cut1 = Path.combine(PathOperation.difference, body, leftEye);
        final cut2 = Path.combine(PathOperation.difference, cut1, rightEye);
        canvas.drawPath(cut2, fill);
        break;

      case CadenzaIcons.google:
        // Exact Google G glyph from google.svg
        final g = Path()
          ..moveTo(21.8, 12.23)
          ..cubicTo(21.8, 11.51, 21.74, 10.82, 21.62, 10.15)
          ..lineTo(12, 10.15)
          ..lineTo(12, 14.09)
          ..lineTo(17.49, 14.09)
          ..cubicTo(17.25, 15.36, 16.53, 16.44, 15.45, 17.17)
          ..lineTo(15.45, 19.73)
          ..lineTo(18.75, 19.73)
          ..cubicTo(20.68, 17.95, 21.8, 15.33, 21.8, 12.23)
          ..close();
        final g2 = Path()
          ..moveTo(12, 22)
          ..cubicTo(14.76, 22, 17.07, 21.09, 18.76, 19.53)
          ..lineTo(15.46, 16.97)
          ..cubicTo(14.55, 17.58, 13.38, 17.95, 12, 17.95)
          ..cubicTo(9.34, 17.95, 7.09, 16.15, 6.28, 13.74)
          ..lineTo(2.87, 13.74)
          ..lineTo(2.87, 16.38)
          ..cubicTo(4.55, 19.72, 8.0, 22, 12, 22)
          ..close();
        final g3 = Path()
          ..moveTo(6.28, 13.74)
          ..cubicTo(6.07, 13.13, 5.95, 12.48, 5.95, 11.8)
          ..cubicTo(5.95, 11.12, 6.07, 10.47, 6.28, 9.86)
          ..lineTo(6.28, 7.22)
          ..lineTo(2.87, 7.22)
          ..cubicTo(2.18, 8.6, 1.79, 10.16, 1.79, 11.8)
          ..cubicTo(1.79, 13.44, 2.18, 15.0, 2.87, 16.38)
          ..close();
        final g4 = Path()
          ..moveTo(12, 6.05)
          ..cubicTo(13.5, 6.05, 14.85, 6.57, 15.91, 7.58)
          ..lineTo(18.84, 4.65)
          ..cubicTo(17.06, 2.99, 14.75, 2, 12, 2)
          ..cubicTo(8.0, 2, 4.55, 4.28, 2.87, 7.62)
          ..lineTo(6.28, 10.26)
          ..cubicTo(7.09, 7.85, 9.34, 6.05, 12, 6.05)
          ..close();
        canvas.drawPath(g, fill);
        canvas.drawPath(g2, fill);
        canvas.drawPath(g3, fill);
        canvas.drawPath(g4, fill);
        break;

      case CadenzaIcons.spotify:
        canvas.drawCircle(const Offset(12, 12), 9.5, stroke);
        final a1 = Path()..moveTo(7.5, 9.8)..cubicTo(10.7, 8.9, 14.2, 9.1, 16.9, 10.5);
        final a2 = Path()..moveTo(8.3, 12.9)..cubicTo(10.9, 12.2, 13.8, 12.4, 16.0, 13.5);
        final a3 = Path()..moveTo(9.1, 15.8)..cubicTo(11.1, 15.3, 13.3, 15.4, 15.0, 16.3);
        canvas.drawPath(a1, stroke);
        canvas.drawPath(a2, stroke);
        canvas.drawPath(a3, stroke);
        break;

      case CadenzaIcons.sparkles:
        final star = Path()
          ..moveTo(12, 3)
          ..lineTo(14.2, 8.8)
          ..lineTo(20, 11)
          ..lineTo(14.2, 13.2)
          ..lineTo(12, 19)
          ..lineTo(9.8, 13.2)
          ..lineTo(4, 11)
          ..lineTo(9.8, 8.8)
          ..close();
        canvas.drawPath(star, stroke..strokeWidth = 1.85);
        final tiny = Path()
          ..moveTo(18.5, 16.5)
          ..lineTo(19.4, 18.6)
          ..lineTo(21.5, 19.5)
          ..lineTo(19.4, 20.4)
          ..lineTo(18.5, 22.5)
          ..lineTo(17.6, 20.4)
          ..lineTo(15.5, 19.5)
          ..lineTo(17.6, 18.6)
          ..close();
        canvas.drawPath(tiny, fill);
        break;

      case CadenzaIcons.share:
        stroke.strokeWidth = 1.85;
        canvas.drawCircle(const Offset(6.5, 12), 2.7, stroke);
        canvas.drawCircle(const Offset(17.5, 6.5), 2.7, stroke);
        canvas.drawCircle(const Offset(17.5, 17.5), 2.7, stroke);
        canvas.drawLine(const Offset(9, 10.7), const Offset(15, 7.7), stroke);
        canvas.drawLine(const Offset(9, 13.3), const Offset(15, 16.3), stroke);
        break;

      case CadenzaIcons.more:
        canvas.drawCircle(const Offset(5, 12), 1.8, fill);
        canvas.drawCircle(const Offset(12, 12), 1.8, fill);
        canvas.drawCircle(const Offset(19, 12), 1.8, fill);
        break;

      case CadenzaIcons.cadenza:
        break;
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CadenzaIconPainter old) =>
      old.icon != icon || old.color != color;
}
