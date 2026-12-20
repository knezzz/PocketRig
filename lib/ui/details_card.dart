import 'package:flutter/material.dart';

import '../data/fleet.dart' show fleet;
import '../main.dart' show AppScope;
import '../models.dart';
import 'account_lines.dart' show AccountRow;
import '../data/agent_questions.dart' show AgentAsk, AskAnswer;
import 'common.dart' show ago;
import 'detail_row.dart';
import 'agent_panels.dart' show hasQuestions;
import 'agent_panels_sheet.dart' show openQuestions;
import 'progress_bar.dart' show ContextBar;
import 'questions_tab.dart';
import 'status_shape.dart';
import 'theme.dart';

/// The canvas's Details card: where the agent runs, with what, and how full it is. The Mac dock's Details tab and the phone's
/// seat sheet both open with it.
class DetailsCard extends StatelessWidget {
  const DetailsCard(this.seat, {super.key, this.mode, this.onMode});
  final Seat seat;

  /// The permission mode as the daemon last said it; null reads the seat's own.
  final String? mode;

  /// Changes the permission mode (the Model row says it, 'asks before commands'); null where it cannot be changed here.
  final VoidCallback? onMode;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final s = seat;
    final pct = s.contextUsedPercent;
    final host = AppScope.read(context).active;
    final pm = PermissionMode.fromWire(mode ?? s.permissionMode);
    final model = s.observedModel ?? s.model; // what it last answered with is what runs, whatever is configured
    DetailRow fact(String label, Widget v, {bool last = false, VoidCallback? onTap}) =>
        DetailRow(label, v, onTap: onTap, padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12), stacked: true, divider: !last);
    return Container(
      decoration: BoxDecoration(color: k.surface, border: Border.all(color: k.border), borderRadius: BorderRadius.circular(kPanelRadius)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (host != null) fact('Computer', Text(host.name, style: TextStyle(fontSize: kText))),
        if (s.cwd != null) fact('Folder', Text(displayPath(s.cwd!), style: mono(context, size: kSmall, color: k.ink))),
        if (model != null || pm != null)
          fact(
              'Model',
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text([model == null ? 'default' : (s.isClaude ? modelLabel(model) : model), if (s.effort != null) 'effort ${s.effort}'].join(' · '),
                    style: TextStyle(fontSize: kText)),
                if (pm != null) Text(pm.hint, style: TextStyle(fontSize: kSmall, color: k.muted)),
              ]),
              onTap: onMode),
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

/// The canvas's Questions card: how many the agent asked, the last two with what you chose, and Show all questions (the full list).
class QuestionsCard extends StatelessWidget {
  const QuestionsCard(this.seat, {super.key});
  final Seat seat;

  @override
  Widget build(BuildContext context) {
    final host = AppScope.read(context).active;
    if (host == null || !hasQuestions(seat)) return const SizedBox.shrink();
    final k = Tokens.of(context);
    final asks = SeatAsks.of(host, seat.sessionName!);
    return ListenableBuilder(
      listenable: Listenable.merge([asks, fleet.feedFor(host)]),
      builder: (context, _) {
        final open = openAsksOf(fleet.feedFor(host), seat).length;
        final asked = asks.total ?? 0;
        if (asked + open == 0) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('Questions', style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: k.ink))),
            if (open > 0) ...[const StatusShape(Status.needsYou, size: 10), const SizedBox(width: 6)],
            Text(questionsLine(asked, open), style: metaText(context, color: open > 0 ? k.wait : k.muted)),
          ]),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(color: k.surface, border: Border.all(color: k.border), borderRadius: BorderRadius.circular(kPanelRadius)),
            clipBehavior: Clip.antiAlias,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final a in asks.closed.take(2))
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: k.divider))),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(a.summary, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w500, color: k.ink)),
                    Text([_chose(a, asks.replies[a.id]), if ((a.updatedAt ?? a.askedAt) != null) ago(a.updatedAt ?? a.askedAt)].join(' · '),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: metaText(context, color: k.muted)),
                  ]),
                ),
              InkWell(
                onTap: () => openQuestions(context, seat),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text('Show all questions', style: TextStyle(fontSize: kText, color: k.accent))),
                  ),
                ),
              ),
            ]),
          ),
        ]);
      },
    );
  }
}

/// The card's second line: 'Chose the sandbox key'. Who answered is only known from the detail read, which this card does not make, so
/// nobody is named ('You chose' is the canvas's known case). A sentence's first letter goes lower case; an option written otherwise
/// ('API key') stays.
String _chose(AgentAsk a, AskAnswer? replied) {
  final line = a.line2(replied: replied);
  const prefix = 'Chose ';
  if (!line.startsWith(prefix)) return line;
  final rest = line.substring(prefix.length);
  return RegExp(r'^[A-Z][a-z]').hasMatch(rest) ? '$prefix${rest[0].toLowerCase()}${rest.substring(1)}' : line;
}
