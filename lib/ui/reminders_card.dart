import 'package:flutter/material.dart';

import '../clock.dart';
import '../data/fleet.dart';
import '../models.dart';
import 'kit.dart';
import 'theme.dart';

/// "every day", "every 12 h", "every 3 days", "every 15 min".
String reminderEvery(int seconds) {
  if (seconds % 86400 == 0) {
    final d = seconds ~/ 86400;
    return d == 1 ? 'every day' : 'every $d days';
  }
  if (seconds % 3600 == 0) return 'every ${seconds ~/ 3600} h';
  return 'every ${(seconds / 60).round()} min';
}

/// [at] in local time: "14:30" today, "tomorrow 08:00", else "Dec 24 08:00"; "due now" once it has passed.
String reminderWhen(DateTime at, [DateTime? now]) {
  final n = now ?? appNow(), t = at.toLocal();
  if (!t.isAfter(n)) return 'due now';
  String two(int v) => v.toString().padLeft(2, '0');
  final clock = '${two(t.hour)}:${two(t.minute)}';
  final days = DateTime(t.year, t.month, t.day).difference(DateTime(n.year, n.month, n.day)).inDays;
  if (days == 0) return clock;
  if (days == 1) return 'tomorrow $clock';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${months[t.month - 1]} ${t.day} $clock';
}

/// Who set it: the Studio by its name, an agent by its seat name.
String reminderSetBy(String? session) => switch (session) {
      null || '' => 'unknown',
      'openrig-studio' => 'OpenRig Studio',
      final s => s.split('@').first,
    };

/// Home's list of the active periodic reminders on every shown computer, read only: who each wakes, what it says, how often, when
/// it fires next and who set it. Nothing when there are none.
class RemindersCard extends StatelessWidget {
  const RemindersCard({super.key, required this.hosts, required this.fleet});
  final List<Host> hosts;
  final Fleet fleet;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final rows = <Widget>[];
    var total = 0;
    for (final h in hosts) {
      final feed = fleet.feedFor(h);
      if (feed.error != null) continue;
      final jobs = [...feed.reminders]..sort((a, b) => (a.nextFire ?? DateTime(9999)).compareTo(b.nextFire ?? DateTime(9999)));
      for (final j in jobs) {
        total++;
        final at = j.target.indexOf('@');
        final seat = at < 0 ? j.target : j.target.substring(0, at);
        final team = at < 0 ? '' : h.rigLabel(j.target.substring(at + 1));
        final next = j.nextFire;
        final message = j.message ?? '(no message)';
        rows.add(RowTile(
          minHeight: 64,
          onTap: () => showDialogOrSheet<void>(
            context,
            narrow: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('$seat${team.isEmpty ? '' : ' · $team'}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                const SizedBox(height: 4),
                Text('${reminderEvery(j.intervalSeconds)} · next ${next == null ? 'unknown' : reminderWhen(next)} · set by ${reminderSetBy(j.registeredBy)}',
                    style: metaText(context, color: k.muted)),
                const SizedBox(height: 12),
                SelectableText(message, style: TextStyle(fontSize: kText)),
              ]),
            ),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$seat${team.isEmpty ? '' : ' · $team'}${hosts.length > 1 ? ' · ${h.name}' : ''}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w500)),
            Text(message, maxLines: 1, overflow: TextOverflow.ellipsis, style: metaText(context, color: k.muted)),
            Text('${reminderEvery(j.intervalSeconds)} · next ${next == null ? 'unknown' : reminderWhen(next)} · set by ${reminderSetBy(j.registeredBy)}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: metaText(context, color: k.muted)),
          ]),
        ));
      }
    }
    if (rows.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionLabel('Reminders · $total'),
        BorderedList(children: rows),
      ]),
    );
  }
}
