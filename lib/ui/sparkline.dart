import 'package:flutter/material.dart';

import '../data/host_stats.dart';

/// A trend line over the last [span] ending at [now]: [value] of each sample, scaled to the window's own min..max (at least [floor] wide). A sample further
/// from the one before than [gap] leaves a break in the line (the app was closed, or the computer off): gaps stay gaps.
class Sparkline extends StatelessWidget {
  const Sparkline({super.key, required this.samples, required this.value, required this.span, required this.now, required this.color, required this.dot, this.floor = 10, this.gap = const Duration(minutes: 12)});
  final List<HostSample> samples;
  final double? Function(HostSample) value;
  final Duration span, gap;
  final DateTime now;
  /// The line (grey) and the dot on the newest point (the level's colour).
  final Color color, dot;

  /// The least range (percent points) the window is scaled over, so a quiet hour does not look like a storm.
  final double floor;

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _SparkPainter(this), size: Size.infinite);
}

class _SparkPainter extends CustomPainter {
  _SparkPainter(this.s);
  final Sparkline s;

  @override
  void paint(Canvas canvas, Size size) {
    final from = s.now.subtract(s.span);
    final shown = [for (final p in s.samples) if (!p.at.isBefore(from) && s.value(p) != null) p];
    if (shown.isEmpty) return;
    final values = [for (final p in shown) s.value(p)!];
    var lo = values.reduce((a, b) => a < b ? a : b), hi = values.reduce((a, b) => a > b ? a : b);
    if (hi - lo < s.floor) {
      final mid = (lo + hi) / 2;
      lo = mid - s.floor / 2;
      hi = mid + s.floor / 2;
    }
    final paint = Paint()
      ..color = s.color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeJoin = StrokeJoin.round;
    final path = Path();
    DateTime? prev;
    Offset? end;
    for (final (i, p) in shown.indexed) {
      final x = size.width * p.at.difference(from).inMilliseconds / s.span.inMilliseconds;
      final y = size.height - 4 - (size.height - 8) * ((values[i] - lo) / (hi - lo)).clamp(0, 1);
      if (prev != null && p.at.difference(prev) <= s.gap) {
        path.lineTo(x, y);
      } else {
        path.moveTo(x, y); // a break: the line stops where the data did
      }
      prev = p.at;
      end = Offset(x, y);
    }
    canvas.drawPath(path, paint);
    canvas.drawCircle(end!, 3, Paint()..color = s.dot);
  }

  @override
  bool shouldRepaint(_SparkPainter old) => old.s.samples != s.samples || old.s.span != s.span || old.s.now != s.now || old.s.color != s.color || old.s.dot != s.dot;
}
