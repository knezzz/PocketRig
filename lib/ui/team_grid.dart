import 'package:flutter/material.dart';

import '../data/fleet.dart' show HostFeed;
import 'questions_tab.dart' show seatStatusOf;

import '../models.dart';
import 'status_shape.dart';
import 'theme.dart';

/// A team's icon: one small square per agent, each in that agent's status colour; 2 columns up to 4 agents, 3 up to 9 (the rest
/// are not drawn). A seat that failed to launch is red; idle and stopped read grey. The words for a screen reader are the counts.
class TeamGrid extends StatelessWidget {
  const TeamGrid(this.rig, {super.key, this.size = 18, this.feed});
  final RigWithSeats rig;

  /// The host's feed: an agent with an ask open to you shows as needing you, as in its row.
  final HostFeed? feed;
  final double size;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final seats = [for (final s in rig.seats) if (s.isAgent) s].take(9).toList();
    final stopped = rig.rig.status == 'stopped';
    Status of(Seat s) => stopped ? Status.stopped : (s.launchFailed ? Status.failed : seatStatusOf(s, feed));
    final statuses = [for (final s in seats) of(s)];
    final colors = [for (final s in statuses) statusInk(s, k)];
    final words = [for (final w in statuses.map((s) => s.label.toLowerCase()).toSet()) '${statuses.where((s) => s.label.toLowerCase() == w).length} $w'];
    return Semantics(
      label: '${seats.length} agents${words.isEmpty ? '' : ': ${words.join(', ')}'}',
      excludeSemantics: true,
      child: SizedBox.square(dimension: size, child: CustomPaint(painter: _GridPainter(colors))),
    );
  }
}

class _GridPainter extends CustomPainter {
  _GridPainter(this.colors);
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    if (colors.isEmpty) return;
    final cols = colors.length <= 4 ? 2 : 3;
    const gap = 2.0;
    final cell = (size.width - (cols - 1) * gap) / cols;
    for (var i = 0; i < colors.length; i++) {
      final r = Rect.fromLTWH(i % cols * (cell + gap), i ~/ cols * (cell + gap), cell, cell);
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(1.5)), Paint()..color = colors[i]);
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => old.colors.length != colors.length || [for (var i = 0; i < colors.length; i++) colors[i] != old.colors[i]].contains(true);
}
