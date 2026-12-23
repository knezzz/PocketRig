import 'package:flutter/material.dart';

import '../data/accounts.dart';
import '../data/usage_rings.dart' show UsageReading;
import '../data/host_store.dart' show isDesktop;
import '../main.dart';
import '../models.dart' show Host;
import 'account_lines.dart' show AccountName, AccountsWatch;
import 'kit.dart';
import 'page_column.dart';
import 'theme.dart';
import 'usage_strip.dart' show HostUsageBar, usageClockPinned, usedColor;

String providerName(String p) => switch (p) { 'claude' => 'Claude', 'codex' => 'Codex', final x => x };

/// How much is used, in a word: the card's pill.
String _word(int pct) => pct >= 80 ? 'Almost out' : (pct >= 60 ? 'Running low' : 'Plenty left');

/// An account (one provider, one login) with the computers that use it. A computer whose account is unknown, or whose
/// numbers don't match the others', has a block of its own.
typedef AccountBlock = ({AccountReading reading, List<String> computers});

List<AccountBlock> accountBlocks(Iterable<Host> hosts, Map<String, List<AccountReading>> all) {
  final blocks = <String, AccountBlock>{};
  for (final h in hosts) {
    for (final r in all[h.id] ?? const <AccountReading>[]) {
      final id = r.key == null ? '${h.id}|${r.provider}' : '${r.key}|${[for (final w in r.windows) '${w.usedPercent}@${w.resetsAt}'].join(',')}';
      final b = blocks.putIfAbsent(id, () => (reading: r, computers: <String>[]));
      b.computers.add(h.name);
      // One online computer with it: not offline.
      if (!r.offline && b.reading.offline) blocks[id] = (reading: r, computers: b.computers);
    }
  }
  return blocks.values.toList();
}

int _most(AccountReading r) => r.windows.fold(0, (m, w) => w.usedPercent > m ? w.usedPercent : m);

/// The person's clock; under a pinned test clock UTC, so a golden reads the same in every time zone.
DateTime _local(DateTime t) => usageClockPinned ? t.toUtc() : t.toLocal();

String _two(int n) => n.toString().padLeft(2, '0');
const _days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

/// 'Resets in 2 h 10 min, at 14:40' within a day, else 'Resets Thursday, 09:00'.
String resetsLine(UsageReading w, DateTime now) {
  if (w.sinceReset(now)) return 'No reading since reset';
  final at = _local(w.resetsAt), left = w.resetsAt.difference(now);
  final clock = '${_two(at.hour)}:${_two(at.minute)}';
  if (left.inMinutes < 1) return 'Resets now';
  if (left.inHours >= 24) return 'Resets ${_days[at.weekday - 1]}, $clock';
  final h = left.inHours, m = left.inMinutes % 60;
  return 'Resets in ${h > 0 ? '$h h ' : ''}${h > 0 && m == 0 ? '' : '$m min'}, at $clock'.replaceAll(' ,', ',');
}

const _about = 'How much of each plan your agents have used. The limits come from Claude and Codex, not from Pocket Rig.';

/// The Usage page: a card per account, which account each computer uses, when it was read, and what the colours mean.
class UsageScreen extends StatelessWidget {
  /// [embedded]: a tab of a computer's page, which has the header.
  const UsageScreen({super.key, this.embedded = false});
  final bool embedded;

  @override
  Widget build(BuildContext context) => AccountsWatch(
        child: Scaffold(
          body: Column(children: [
            // A phone: arrow and title on one row, the sentence under it at the page margin (see _body).
            if (!embedded) PageHeader(title: 'Usage', subtitle: isDesktop ? const Text(_about) : null),
            Expanded(child: ValueListenableBuilder(valueListenable: accountsNow, builder: (context, all, _) => _body(context, all))),
          ]),
        ),
      );

  Widget _body(BuildContext context, Map<String, List<AccountReading>> all) {
    final k = Tokens.of(context);
    final hosts = AppScope.of(context).hosts;
    final blocks = accountBlocks(hosts, all)..sort((a, b) => _most(b.reading).compareTo(_most(a.reading)));
    if (blocks.isEmpty) {
      return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('No usage readings yet.', style: TextStyle(color: k.muted))));
    }
    final updated = [for (final b in blocks) for (final w in b.reading.windows) w.asOf].fold<DateTime?>(null, (m, t) => m == null || t.isAfter(m) ? t : m);
    return PageColumn(
      maxWidth: capWidth(1200),
      alignment: Alignment.topLeft,
      child: ListView(padding: isDesktop ? pagePadding(bottom: 24).copyWith(top: embedded ? 24 : 4) : EdgeInsets.fromLTRB(16, embedded ? 12 : 8, 16, 24), children: [
        if (!isDesktop) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(_about, style: TextStyle(fontSize: kSmall, color: k.muted))),
        LayoutBuilder(builder: (context, box) {
          final cards = [for (final b in blocks) _AccountCard(b)];
          if (box.maxWidth < 640) {
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final c in cards) Padding(padding: const EdgeInsets.only(bottom: 12), child: c)]);
          }
          // Three across; a fourth starts a new row.
          // At least 360 wide: one account in a third of a narrow window was a squeezed column with the rest empty.
          final w = ((box.maxWidth - 32) / 3).clamp(360.0, box.maxWidth).toDouble();
          return Wrap(spacing: 16, runSpacing: 16, children: [for (final c in cards) SizedBox(width: w, child: c)]);
        }),
        const SizedBox(height: 22),
        _Computers([for (final h in hosts) if ((all[h.id] ?? const []).isNotEmpty) (h.name, all[h.id]!)]),
        const SizedBox(height: 14),
        if (updated != null)
          Row(children: [
            Icon(Icons.schedule, size: 16, color: k.muted),
            const SizedBox(width: 8),
            Flexible(child: Text('Updated every few minutes. Last updated ${_two(_local(updated).hour)}:${_two(_local(updated).minute)}.', style: TextStyle(fontSize: kSmall, color: k.muted))),
          ]),
        const SizedBox(height: 12),
        Wrap(spacing: 14, runSpacing: 4, children: [
          Text("Colour follows how much is used, for plans and for an agent's context:", style: TextStyle(fontSize: kSmall, color: k.muted)),
          Text('grey under 60%', style: TextStyle(fontSize: kSmall, color: k.muted)),
          Text('amber 60 to 79%', style: TextStyle(fontSize: kSmall, color: usedColor(60, k), fontWeight: FontWeight.w600)),
          Text('red 80% and up', style: TextStyle(fontSize: kSmall, color: usedColor(80, k), fontWeight: FontWeight.w600)),
        ]),
      ]),
    );
  }
}

class _AccountCard extends StatelessWidget {
  const _AccountCard(this.block);
  final AccountBlock block;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final r = block.reading, now = HostUsageBar.clock();
    final most = _most(r);
    final (fill, line) = most >= 80 ? (k.removedFill, k.removed.withValues(alpha: .5)) : most >= 60 ? (k.waitFill, k.waitLine) : (k.surface, k.border);
    final name = providerName(r.provider);
    return Semantics(
      container: true,
      label: '$name, ${r.email ?? ''}, ${r.windows.isEmpty ? 'no reading' : _word(most)}',
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
        decoration: BoxDecoration(color: fill, border: Border.all(color: line), borderRadius: BorderRadius.circular(kRadius)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: k.control, shape: BoxShape.circle),
              child: Text(name.substring(0, 1), style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600)),
                if (r.email != null) AccountName(r.email!, style: TextStyle(fontSize: kSmall, color: k.muted)),
              ]),
            ),
            if (r.windows.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                decoration: BoxDecoration(color: k.surface, border: Border.all(color: line), borderRadius: BorderRadius.circular(999)),
                child: Text(_word(most), style: TextStyle(fontSize: kSmall, fontWeight: FontWeight.w600, color: usedColor(most, k))),
              ),
          ]),
          const SizedBox(height: 14),
          Row(children: [
            Icon(Icons.desktop_windows_outlined, size: 16, color: k.muted),
            const SizedBox(width: 8),
            Expanded(child: Text('Used on ${_join(block.computers)}', style: TextStyle(fontSize: kSmall, color: k.muted))),
          ]),
          if (r.windows.isEmpty)
            Padding(padding: const EdgeInsets.only(top: 14), child: Text(r.offline ? 'No reading while it is offline' : 'No reading yet', style: TextStyle(fontSize: kSmall, color: k.muted)))
          else
            for (final w in r.windows) Padding(padding: const EdgeInsets.only(top: 14), child: _Meter(w, now)),
        ]),
      ),
    );
  }
}

String _join(List<String> names) => names.length < 2 ? names.join() : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';

class _Meter extends StatelessWidget {
  const _Meter(this.w, this.now);
  final UsageReading w;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final label = w.window == 'weekly' ? 'Weekly limit' : '5-hour limit';
    final c = w.stale(now) ? k.faint : usedColor(w.usedPercent, k);
    return Semantics(
      container: true,
      label: '$label, ${w.sinceReset(now) ? 'no reading' : '${w.usedPercent}% used'}, ${resetsLine(w, now)}${w.stale(now) ? ', old reading' : ''}',
      excludeSemantics: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w500))),
          Text(w.sinceReset(now) ? 'No reading' : '${w.usedPercent}% used', style: TextStyle(fontWeight: FontWeight.w600, color: w.usedPercent >= 60 ? c : null)),
        ]),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: SizedBox(
            height: 8,
            child: Stack(children: [
              Positioned.fill(child: ColoredBox(color: k.border)),
              FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: (w.usedPercent / 100).clamp(0.0, 1.0), heightFactor: 1, child: ColoredBox(color: c)),
            ]),
          ),
        ),
        const SizedBox(height: 6),
        Text('${resetsLine(w, now)}${w.stale(now) ? ' · old reading' : ''}', style: TextStyle(fontSize: kSmall, color: k.muted)),
      ]),
    );
  }
}

/// Which account each computer uses: its name, then the providers and the login.
class _Computers extends StatelessWidget {
  const _Computers(this.rows);
  final List<(String, List<AccountReading>)> rows;

  String _says(List<AccountReading> rs) {
    final byEmail = <String?, List<String>>{};
    for (final r in rs) {
      byEmail.putIfAbsent(r.email, () => []).add(providerName(r.provider));
    }
    return [for (final e in byEmail.entries) '${_join(e.value)}${e.key == null ? '' : ', ${e.key}'}'].join('; ');
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return Panel(
      padding: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 12), child: Text('Which account each computer uses', style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600))),
        for (final (name, rs) in rows) ...[
          Divider(height: 1, color: k.border),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: Row(children: [
              Icon(Icons.desktop_windows_outlined, size: 20, color: k.muted),
              const SizedBox(width: 12),
              Expanded(child: Text(name, style: const TextStyle(fontWeight: FontWeight.w500))),
              const SizedBox(width: 12),
              Flexible(child: Text(_says(rs), textAlign: TextAlign.end, style: TextStyle(color: k.muted))),
            ]),
          ),
        ],
      ]),
    );
  }
}

/// The Usage card of the sidebar and the phone's Home: the account that is closest to its limit, one bar, where it resets.
/// Nothing while no account has a reading.
class UsageCard extends StatelessWidget {
  const UsageCard({super.key, required this.onTap, this.selected = false});
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) => AccountsWatch(
        child: ValueListenableBuilder(
          valueListenable: accountsNow,
          builder: (context, all, _) {
            final k = Tokens.of(context);
            final now = HostUsageBar.clock();
            (AccountReading, UsageReading)? top;
            for (final rs in all.values) {
              for (final r in rs) {
                for (final w in r.windows) {
                  if (top == null || w.usedPercent > top.$2.usedPercent) top = (r, w);
                }
              }
            }
            if (top == null) return const SizedBox.shrink();
            final (r, w) = top;
            final c = usedColor(w.usedPercent, k);
            final window = w.window == 'weekly' ? 'weekly' : '5-hour';
            return Semantics(
              button: true,
              onTap: onTap,
              excludeSemantics: true,
              label: 'Usage: ${providerName(r.provider)} ${w.usedPercent}% of the $window limit used',
              child: Material(
                color: selected ? k.selected : k.surface,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: k.border)),
                child: InkWell(
                  onTap: onTap,
                  customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Row(children: [
                        Icon(Icons.speed, size: 16, color: k.ink),
                        const SizedBox(width: 8),
                        const Expanded(child: Text('Usage', style: TextStyle(fontWeight: FontWeight.w600))),
                        Text('${w.usedPercent}%', style: TextStyle(fontWeight: FontWeight.w600, color: w.usedPercent >= 60 ? c : null)),
                      ]),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: SizedBox(
                          height: 6,
                          child: Stack(children: [
                            Positioned.fill(child: ColoredBox(color: k.border)),
                            FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: (w.usedPercent / 100).clamp(0.0, 1.0), heightFactor: 1, child: ColoredBox(color: c)),
                          ]),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text('${providerName(r.provider)} $window limit · resets in ${w.resetsIn(now)}', style: TextStyle(fontSize: kSmall, color: k.muted)),
                    ]),
                  ),
                ),
              ),
            );
          },
        ),
      );
}
