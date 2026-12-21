import 'package:flutter/material.dart';

import '../data/host_stats.dart';

/// A trend line over the last [span] ending at [now]: [value] of each sample, 0..[max] top to bottom of the box. A sample further
/// from the one before than [gap] leaves a break in the line (the app was closed, or the computer off): gaps stay gaps.
class Sparkline extends StatelessWidget {
  const Sparkline({super.key, required this.samples, required this.value, required this.span, required this.now, required this.color, this.max = 100, this.gap = const Duration(minutes: 12)});
  final List<HostSample> samples;
  final double? Function(HostSample) value;
  final Duration span, gap;
  final DateTime now;
  final Color color;
  final double max;

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _SparkPainter(this), size: Size.infinite);
}

class _SparkPainter extends CustomPainter {
  _SparkPainter(this.s);
  final Sparkline s;

  @override
  void paint(Canvas canvas, Size size) {
    final from = s.now.subtract(s.span);
    final paint = Paint()
      ..color = s.color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeJoin = StrokeJoin.round;
    final dot = Paint()..color = s.color;
    final path = Path();
    DateTime? prev;
    var open = false;
    for (final p in s.samples) {
      final v = s.value(p);
      if (v == null || p.at.isBefore(from)) continue;
      final x = size.width * p.at.difference(from).inMilliseconds / s.span.inMilliseconds;
      final y = size.height - size.height * (v / s.max).clamp(0, 1) * 0.92 - 1;
      if (open && prev != null && p.at.difference(prev) <= s.gap) {
        path.lineTo(x, y);
      } else {
        if (open) {} // the break: the line stops where the data did
        path.moveTo(x, y);
        canvas.drawCircle(Offset(x, y), 0.75, dot); // a lone point still shows
      }
      open = true;
      prev = p.at;
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_SparkPainter old) => old.s.samples != s.samples || old.s.span != s.span || old.s.now != s.now || old.s.color != s.color;
}
