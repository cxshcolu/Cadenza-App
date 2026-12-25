import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/cadenza_theme.dart';

class CadenzaMark extends StatelessWidget {
  final double size;
  final Color? arcColor;
  final Color? barsColor;
  final bool showBadge;
  final double pullFraction;

  const CadenzaMark({
    super.key,
    this.size = 24.0,
    this.arcColor,
    this.barsColor,
    this.showBadge = false,
    this.pullFraction = 0.0,
  });

  /// Monochrome variant for navigation bar / toolbar icons.
  const CadenzaMark.mono({
    super.key,
    this.size = 24.0,
    required Color color,
    this.pullFraction = 0.0,
  })  : arcColor = color,
        barsColor = color,
        showBadge = false;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _CadenzaMarkPainter(
        arcColor: arcColor ?? CadenzaColors.defaultAccent,
        barsColor: barsColor ?? const Color(0xFFF8FAFC),
        showBadge: showBadge,
        pullFraction: pullFraction,
      ),
    );
  }
}

class _CadenzaMarkPainter extends CustomPainter {
  final Color arcColor;
  final Color barsColor;
  final bool showBadge;
  final double pullFraction;

  _CadenzaMarkPainter({
    required this.arcColor,
    required this.barsColor,
    required this.showBadge,
    required this.pullFraction,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // When showBadge is true, map the full 512x512 SVG (including rounded dark tile).
    // When false, zoom tightly onto the glyph bounds (120..392) so it fills `size` cleanly.
    final double scale;
    final double offset;
    if (showBadge) {
      scale = size.width / 512.0;
      offset = 0.0;
    } else {
      scale = size.width / 276.0;
      offset = -118.0 * scale;
    }

    canvas.save();
    canvas.translate(offset, offset);
    canvas.scale(scale, scale);

    if (showBadge) {
      final bgRect = RRect.fromRectAndRadius(
        const Rect.fromLTWH(32, 32, 448, 448),
        const Radius.circular(112),
      );
      canvas.drawRRect(bgRect, Paint()..color = const Color(0xFF0D0F14));

      final rimRect = RRect.fromRectAndRadius(
        const Rect.fromLTWH(48, 48, 416, 416),
        const Radius.circular(98),
      );
      canvas.drawRRect(
        rimRect,
        Paint()
          ..color = const Color(0x14FFFFFF)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4,
      );
    }

    // Exact SVG path: M 256 142 A 114 114 0 1 0 370 256
    // Center (256, 256), radius 114, open on upper-right quadrant (0 rad clockwise 270 deg to 3*pi/2).
    final arcPaint = Paint()
      ..color = arcColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 26
      ..strokeCap = StrokeCap.round;

    final sweep = math.pi * 1.5 * (1.0 - 0.45 * pullFraction).clamp(0.4, 1.0);
    final startAngle = 0.0 + pullFraction * 1.6;
    canvas.drawArc(
      Rect.fromCircle(center: const Offset(256, 256), radius: 114),
      startAngle,
      sweep,
      false,
      arcPaint,
    );

    // Exact asymmetric waveform bars from cadenza-mark.svg
    final barPaint = Paint()
      ..color = barsColor
      ..style = PaintingStyle.fill;

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(206, 218, 24, 76),
        const Radius.circular(12),
      ),
      barPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(246, 186, 24, 140),
        const Radius.circular(12),
      ),
      barPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(286, 228, 24, 56),
        const Radius.circular(12),
      ),
      barPaint,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CadenzaMarkPainter old) =>
      old.arcColor != arcColor ||
      old.barsColor != barsColor ||
      old.showBadge != showBadge ||
      old.pullFraction != pullFraction;
}
