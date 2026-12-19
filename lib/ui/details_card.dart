import 'package:flutter/material.dart';

import '../main.dart' show AppScope;
import '../models.dart';
import 'account_lines.dart' show AccountRow;
import 'detail_row.dart';
import 'progress_bar.dart' show ContextBar;
import 'theme.dart';

/// The canvas's Details card: where the agent runs, with what, and how full it is. The Mac dock's Details tab and the phone's
/// seat sheet both open with it.
class DetailsCard extends StatelessWidget {
  const DetailsCard(this.seat, {super.key});
  final Seat seat;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final s = seat;
    final pct = s.contextUsedPercent;
    final host = AppScope.read(context).active;
    DetailRow fact(String label, Widget v, {bool last = false}) =>
        DetailRow(label, v, padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12), stacked: true, divider: !last);
    return Container(
      decoration: BoxDecoration(color: k.surface, border: Border.all(color: k.border), borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (host != null) fact('Computer', Text(host.name, style: TextStyle(fontSize: kText))),
        if (s.cwd != null) fact('Folder', Text(displayPath(s.cwd!), style: mono(context, size: kSmall, color: k.ink))),
        if (s.model != null) fact('Model', Text([modelLabel(s.model!), if (s.effort != null) 'effort ${s.effort}'].join(' · '), style: TextStyle(fontSize: kText))),
        if (s.isAgent) AccountRow(s.runtime, padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12), stacked: true),
        if (pct != null)
          fact('Context', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ContextBar(pct, height: 6),
            const SizedBox(height: 4),
            Text('${pct.round()}% of the conversation window used', style: metaText(context, size: kSmall, color: k.muted)),
          ]), last: true),
      ]),
    );
  }
}
