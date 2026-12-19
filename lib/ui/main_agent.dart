import 'package:flutter/material.dart';

import '../models.dart';
import 'theme.dart';

/// The five-point star: the mark of a team's main agent (the daemon's `representative`, [Seat.isMain]).
class MainStar extends StatelessWidget {
  const MainStar({super.key, this.size = 14, this.outline = false, this.color});
  final double size;
  final bool outline;
  final Color? color;

  @override
  Widget build(BuildContext context) => Icon(outline ? Icons.star_border : Icons.star,
      size: size, color: color ?? (outline ? Tokens.of(context).muted : Tokens.of(context).ink), semanticLabel: 'Main agent');
}

/// The agent's mark in a list: a star after its name when it is its team's main one. Muted, never amber.
class MainMarkOfSeat extends StatelessWidget {
  const MainMarkOfSeat(this.seat, {super.key});
  final Seat? seat;

  @override
  Widget build(BuildContext context) => seat?.isMain != true
      ? const SizedBox.shrink()
      : Padding(padding: const EdgeInsets.only(left: 6), child: MainStar(size: 12, color: Tokens.of(context).muted));
}
