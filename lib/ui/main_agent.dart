import 'package:flutter/material.dart';

import '../models.dart';
import 'theme.dart';

/// The agent's mark in a list: a muted star after its name when it is its team's main one (the daemon's `representative`,
/// [Seat.isMain]). Never amber.
class MainMarkOfSeat extends StatelessWidget {
  const MainMarkOfSeat(this.seat, {super.key});
  final Seat? seat;

  @override
  Widget build(BuildContext context) => seat?.isMain != true
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(left: 6),
          child: Icon(Icons.star, size: 12, color: Tokens.of(context).muted, semanticLabel: 'Main agent'));
}
