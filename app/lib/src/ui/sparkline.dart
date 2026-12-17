import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Compact 60-sample speed sparkline with gradient area fill.
class SpeedSparkline extends StatelessWidget {
  const SpeedSparkline({
    super.key,
    required this.samples,
    required this.color,
    this.width,
    this.height = 34,
    this.capacity = 60,
  });

  final List<int> samples;
  final Color color;
  final double? width;
  final double height;
  final int capacity;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: _SparklinePainter(samples: samples, color: color, capacity: capacity),
      ),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  _SparklinePainter({
    required this.samples,
    required this.color,
    required this.capacity,
  });

  final List<int> samples;
  final Color color;
  final int capacity;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || samples.length < 2) return;
    final pts = samples.length > capacity ? samples.sublist(samples.length - capacity) : samples;
    var maxVal = 1;
    for (final v in pts) {
      if (v > maxVal) maxVal = v;
    }
    final ceiling = maxVal * 1.15;
    final step = size.width / math.max(1, capacity - 1);
    final off = (capacity - pts.length) * step;

    final line = Path();
    for (var i = 0; i < pts.length; i++) {
      final x = off + i * step;
      final y = size.height - 2 - (pts[i] / ceiling) * (size.height - 6);
      if (i == 0) {
        line.moveTo(x, y);
      } else {
        line.lineTo(x, y);
      }
    }

    final fill = Path.from(line)
      ..lineTo(off + (pts.length - 1) * step, size.height)
      ..lineTo(off, size.height)
      ..close();

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [color.withValues(alpha: 0.28), color.withValues(alpha: 0.0)],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawPath(fill, fillPaint);

    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(line, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter oldDelegate) {
    return oldDelegate.color != color ||
        oldDelegate.samples.length != samples.length ||
        (samples.isNotEmpty && oldDelegate.samples.isNotEmpty && oldDelegate.samples.last != samples.last);
  }
}
