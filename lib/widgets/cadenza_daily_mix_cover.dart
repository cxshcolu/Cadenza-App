import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'cadenza_mark.dart';

class CadenzaDailyMixCover extends StatelessWidget {
  final int number;
  final Color color;
  final String thumbnail;
  final double size;
  final double borderRadius;

  const CadenzaDailyMixCover({
    super.key,
    required this.number,
    required this.color,
    required this.thumbnail,
    required this.size,
    this.borderRadius = 16,
  });

  static const mixColors = <Color>[
    Color(0xFFF5A623),
    Color(0xFF7B9CFF),
    Color(0xFFF472B6),
    Color(0xFF34D399),
    Color(0xFFA78BFA),
    Color(0xFF38BDF8),
  ];

  static Color colorForNumber(int number) =>
      mixColors[(number - 1).clamp(0, 99) % mixColors.length];

  @override
  Widget build(BuildContext context) {
    final numStr = number.toString().padLeft(2, '0');
    final scale = size / 152.0;

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (thumbnail.isNotEmpty)
              CachedNetworkImage(
                imageUrl: thumbnail,
                fit: BoxFit.cover,
                color: color.withValues(alpha: 0.42),
                colorBlendMode: BlendMode.modulate,
              )
            else
              Container(color: color.withValues(alpha: 0.28)),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    color.withValues(alpha: 0.30),
                    const Color(0xDC0D0F14),
                  ],
                ),
              ),
            ),
            // Top-right concentric acoustic circle rings (exact match to Cadenza Desktop!)
            CustomPaint(
              painter: _ConcentricRingsPainter(color: color),
            ),
            // Top-left dark frosted rounded square Cadenza emblem badge
            Positioned(
              top: 10 * scale,
              left: 10 * scale,
              child: Container(
                width: 28 * scale,
                height: 28 * scale,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.46),
                  borderRadius: BorderRadius.circular(8 * scale),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 0.8),
                ),
                alignment: Alignment.center,
                child: CadenzaMark.mono(size: 16 * scale, color: Colors.white),
              ),
            ),
            // Bottom-left bold MIX 01..06 + colored accent bar
            Positioned(
              left: 12 * scale,
              bottom: 12 * scale,
              right: 12 * scale,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RichText(
                    text: TextSpan(
                      style: TextStyle(
                        fontSize: 22 * scale,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.6,
                      ),
                      children: [
                        const TextSpan(text: 'MIX ', style: TextStyle(color: Colors.white)),
                        TextSpan(text: numStr, style: TextStyle(color: color)),
                      ],
                    ),
                  ),
                  SizedBox(height: 5 * scale),
                  Container(
                    width: 28 * scale,
                    height: 3 * scale,
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConcentricRingsPainter extends CustomPainter {
  final Color color;
  _ConcentricRingsPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.94, size.height * 0.06);
    for (final frac in const [0.22, 0.38, 0.54]) {
      canvas.drawCircle(
        center,
        size.width * frac,
        Paint()
          ..color = Color.lerp(color, Colors.white, 0.25)!.withValues(alpha: 0.22)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.15,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ConcentricRingsPainter old) => old.color != color;
}
