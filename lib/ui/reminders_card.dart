import 'package:flutter/material.dart';

import '../clock.dart';
import '../data/fleet.dart';
import '../data/host_store.dart' show isDesktop;
import '../models.dart';
import 'home_body.dart' show homeHeadingStyle;
import 'kit.dart';
import 'theme.dart';

/// "every day", "every 12 h", "every 3 days", "every 15 min".
String reminderEvery(int seconds) {
  if (seconds % 86400 == 0) {
    final d = seconds ~/ 86400;
    return d == 1 ? 'every day' : 'every $d days';
  }
  if (seconds % 3600 == 0) return 'every ${seconds ~/ 3600} h';
  return 'every ${(seconds / 60).round().clamp(1, 1 << 30)} min';
}

/// [at] in local time: "14:30" today, "tomorrow 08:00", else "Dec 24 08:00"; "due now" once it has passed.
String reminderWhen(DateTime at, [DateTime? now]) {
  final n = (now ?? appNow()).toLocal(), t = at.toLocal();
  if (!t.isAfter(n)) return 'due now';
  String two(int v) => v.toString().padLeft(2, '0');
  final clock = '${two(t.hour)}:${two(t.minute)}';
  final today = DateTime(n.year, n.month, n.day), tomorrow = DateTime(n.year, n.month, n.day + 1); // calendar days, not 24 h blocks (DST)
  if (t.year == today.year && t.month == today.month && t.day == today.day) return clock;
  if (t.year == tomorrow.year && t.month == tomorrow.month && t.day == tomorrow.day) return 'tomorrow $clock';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${months[t.month - 1]} ${t.day} $clock';
}

/// "next 14:30", "next Dec 25 08:00", but "tomorrow 08:00" (no "next" before it).
String reminderNext(DateTime at, [DateTime? now]) {
  final w = reminderWhen(at, now);
  return w.startsWith('tomorrow') || w == 'due now' ? w : 'next $w';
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
          arrow: true,
          onTap: () => showDialogOrSheet<void>(
            context,
            narrow: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('$seat${team.isEmpty ? '' : ' · $team'}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                const SizedBox(height: 4),
                Text('${reminderEvery(j.intervalSeconds)} · ${next == null ? 'next unknown' : reminderNext(next)} · set by ${reminderSetBy(j.registeredBy)}',
                    style: metaText(context, color: k.muted)),
                const SizedBox(height: 12),
                SelectableText(message, style: TextStyle(fontSize: kText)),
              ]),
            ),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$seat${team.isEmpty ? '' : ' · $team'}${hosts.length > 1 ? ' · ${h.name}' : ''}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w500)),
            Text(message, maxLines: 2, overflow: TextOverflow.ellipsis, style: metaText(context, color: k.muted)),
            // Whole parts per line: all on one line with ' · ' when they fit, else when it is said of when, then who set it below.
            LayoutBuilder(builder: (context, box) {
              // The text's real style (the theme's font under it), so the measure is what the Text will draw.
              final style = DefaultTextStyle.of(context).style.merge(metaText(context, color: k.muted));
              final when = '${reminderEvery(j.intervalSeconds)} · ${next == null ? 'next unknown' : reminderNext(next)}';
              final by = 'set by ${reminderSetBy(j.registeredBy)}';
              final joined = TextPainter(text: TextSpan(text: '$when · $by', style: style), textDirection: TextDirection.ltr, maxLines: 1)
                ..layout(maxWidth: double.infinity);
              if (joined.width <= box.maxWidth) return Text('$when · $by', style: style);
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(when, style: style), Text(by, style: style)]);
            }),
          ]),
        ));
      }
    }
    if (rows.isEmpty) return const SizedBox.shrink();
    return Padding(
      // The gap the other sections have above them; the heading in their style (Projects, Working now).
      padding: EdgeInsets.only(top: isDesktop ? 32 : 20, bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text('Reminders · $total', style: homeHeadingStyle(k)),
        ),
        BorderedList(children: rows),
      ]),
    );
  }
}
