import 'package:flutter/material.dart';

import '../models.dart';
import 'theme.dart';

/// The agent's mark in a list when it is its team's main one (the daemon's `representative`, [Seat.isMain]): the word 'main'
/// after its name, 12 px Inter 400, muted; with [pill] an outlined pill (12 px 500, the line colour border), as on the Agents tab.
class MainMarkOfSeat extends StatelessWidget {
  const MainMarkOfSeat(this.seat, {super.key, this.pill = false});
  final Seat? seat;
  final bool pill;

  @override
  Widget build(BuildContext context) {
    if (seat?.isMain != true) return const SizedBox.shrink();
    final k = Tokens.of(context);
    final word = Text('main', maxLines: 1, style: TextStyle(fontSize: 12, fontWeight: pill ? FontWeight.w500 : FontWeight.w400, height: 1.2, color: k.muted));
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: pill
          ? DecoratedBox(
              decoration: BoxDecoration(border: Border.all(color: k.border), borderRadius: BorderRadius.circular(10)),
              child: Padding(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1), child: word))
          : word,
    );
  }
}
