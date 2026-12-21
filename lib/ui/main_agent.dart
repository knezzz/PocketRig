import 'package:flutter/material.dart';

import '../main.dart' show AppScope;
import '../models.dart';
import 'common.dart' show toast;
import 'kit.dart' show showDialogOrSheet;
import 'option_sheet.dart' show OptionSheet;
import 'theme.dart';

/// Makes [s] the main agent of its team in this app (no change to the team or its routing), or with [s] null gives the team
/// ([hostId], [rigId]) its default, the daemon's representative, back. Every list reads [Seat.isMain], so all update at once.
Future<void> setMainAgent(BuildContext context, String hostId, String rigId, Seat? s) async {
  final store = AppScope.read(context);
  await store.setMainPick(hostId, rigId, s?.sessionName);
  if (context.mounted) toast(context, s == null ? 'Back to the team\'s default main agent' : '${s.logicalId} is now the main agent');
}

/// The choice of main agent for one team: its agents, the current one checked, and 'Use the team\'s default'.
Future<void> changeMainAgent(BuildContext context, String hostId, String rigId, List<Seat> seats) async {
  final agents = [for (final s in seats) if (s.isAgent && s.sessionName != null) s];
  if (agents.isEmpty) return;
  final rep = agents.where((s) => s.isRepresentative).firstOrNull;
  final current = agents.where((s) => s.isMain).firstOrNull;
  final hasPick = agents.any((s) => s.hasMainPick);
  final picked = await showDialogOrSheet<(String?,)>(
    context,
    dialogTop: 20,
    child: OptionSheet<String?>(
      title: 'Choose a main agent',
      wrap: true,
      current: hasPick ? current?.sessionName : null,
      options: [
        (null, 'Use the team\'s default', rep == null ? 'The team has none' : rep.logicalId),
        for (final s in agents) (s.sessionName, s.logicalId, null),
      ],
    ),
  );
  if (picked == null || !context.mounted) return;
  final name = picked.$1;
  await setMainAgent(context, hostId, rigId, name == null ? null : agents.firstWhere((s) => s.sessionName == name));
}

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
