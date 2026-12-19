import 'package:flutter/material.dart';

import '../data/accounts.dart';
import '../main.dart';
import '../models.dart' show Host;
import 'detail_row.dart';
import 'kit.dart' show Panel, RuntimeGlyph;
import 'theme.dart';
import 'usage_strip.dart' show HostUsageBar, HostUsageLine, usageColor, usageSays;

/// Has the accounts read while [child] is on screen (not while another route covers it): see [AccountsNow.watch]. Every
/// screen that shows account usage is wrapped in one.
class AccountsWatch extends StatefulWidget {
  const AccountsWatch({super.key, required this.child});
  final Widget child;

  @override
  State<AccountsWatch> createState() => _AccountsWatchState();
}

class _AccountsWatchState extends State<AccountsWatch> {
  VoidCallback? _stop;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (TickerMode.valuesOf(context).enabled) {
      final store = AppScope.read(context);
      _stop ??= accountsNow.watch(() => store.hosts);
    } else {
      _stop?.call();
      _stop = null;
    }
  }

  @override
  void dispose() {
    _stop?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

String _providerName(String provider) => switch (provider) { 'claude' => 'Claude', 'codex' => 'Codex', final p => p };

/// An email cut in the middle, so its domain stays readable.
class AccountName extends StatelessWidget {
  const AccountName(this.name, {super.key, required this.style});
  final String name;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final at = name.lastIndexOf('@');
    // As wide as what is drawn, not the room offered: a cut name leaves no gap before the domain.
    Text text(String s) => Text(s, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, textWidthBasis: TextWidthBasis.longestLine, style: style);
    if (at <= 0) return text(name);
    return LayoutBuilder(
        builder: (context, box) => Row(mainAxisSize: MainAxisSize.min, children: [
              Flexible(child: text(name.substring(0, at))),
              ConstrainedBox(constraints: BoxConstraints(maxWidth: box.maxWidth * 0.75), child: text(name.substring(at))),
            ]));
  }
}

/// One account on one computer: the provider's logo and the name it is known by (the provider alone when the computer
/// can't say), then its 5-hour and weekly bars.
class AccountEntry extends StatelessWidget {
  const AccountEntry(this.reading, {super.key});
  final AccountReading reading;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final provider = _providerName(reading.provider);
    return Semantics(
      container: true,
      label: [reading.email ?? provider, '$provider usage', for (final w in reading.windows) usageSays(w, HostUsageBar.clock())].join(', '),
      excludeSemantics: true,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          RuntimeGlyph(reading.provider == 'claude' ? 'claude-code' : reading.provider, size: 14),
          // 14 and 5: in the sidebar the name starts where the computer's does.
          const SizedBox(width: 5),
          Expanded(child: AccountName(reading.email ?? provider, style: metaText(context, color: k.muted))),
        ]),
        if (reading.windows.isNotEmpty) HostUsageLine(readings: reading.windows),
      ]),
    );
  }
}

/// The accounts of one computer, under its heading. Nothing for a computer with no reading.
class AccountLines extends StatelessWidget {
  const AccountLines(this.host, {super.key, this.padding = EdgeInsets.zero});
  final Host host;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: accountsNow,
        builder: (context, all, _) {
          final mine = all[host.id] ?? const <AccountReading>[];
          if (mine.isEmpty) return const SizedBox.shrink();
          return Padding(
            padding: padding,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final (i, r) in mine.indexed) ...[if (i > 0) const SizedBox(height: 4), AccountEntry(r)],
            ]),
          );
        },
      );
}

/// A window per row (Settings, Details), with its reset time where there is room beside the bar ([resets]).
class AccountWindows extends StatelessWidget {
  const AccountWindows(this.reading, {super.key, this.resets = false});
  final AccountReading reading;
  final bool resets;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final now = HostUsageBar.clock();
    if (reading.windows.isEmpty) {
      return Text(reading.offline ? 'No reading while it is offline' : 'No reading yet', style: TextStyle(fontSize: kSmall, color: k.muted));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final w in reading.windows)
        Row(children: [
          Expanded(child: HostUsageLine(readings: [w])),
          if (resets) ...[
            const SizedBox(width: 8),
            // The bar already says the reset to a screen reader.
            ExcludeSemantics(child: SizedBox(width: 120, child: Text('resets in ${w.resetsIn(now)}', maxLines: 1, style: TextStyle(fontSize: kSmall, color: k.muted)))),
          ],
        ]),
    ]);
  }
}

/// Settings, Usage: one block per account with the computers that use it. A computer whose account is unknown, or whose
/// numbers don't match the others', has a block of its own.
class AccountsList extends StatelessWidget {
  const AccountsList({super.key, required this.heading});

  /// Drawn above the blocks, only when there are any.
  final Widget Function(Widget child) heading;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: accountsNow,
        builder: (context, all, _) {
          final k = Tokens.of(context);
          final blocks = <String, (AccountReading, List<String>)>{};
          for (final h in AppScope.of(context).hosts) {
            for (final r in all[h.id] ?? const <AccountReading>[]) {
              final id = r.key == null
                  ? '${h.id}|${r.provider}'
                  : '${r.key}|${[for (final w in r.windows) '${w.usedPercent}@${w.resetsAt}'].join(',')}';
              final b = blocks.putIfAbsent(id, () => (r, []));
              b.$2.add(h.name);
              // One online computer with it: not offline.
              if (!r.offline && b.$1.offline) blocks[id] = (r, b.$2);
            }
          }
          if (blocks.isEmpty) return const SizedBox.shrink();
          return heading(Panel(
            padding: const EdgeInsets.fromLTRB(15, 13, 15, 13),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final (i, (r, computers)) in blocks.values.indexed) ...[
                if (i > 0) const SizedBox(height: 14),
                AccountName(r.email ?? _providerName(r.provider), style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: k.ink)),
                Text('${_providerName(r.provider)}, on ${computers.join(' and ')}', style: TextStyle(fontSize: kSmall, color: k.muted)),
                const SizedBox(height: 4),
                AccountWindows(r, resets: true),
              ],
            ]),
          ));
        },
      );
}

/// Details: the account an agent's computer (the active one) is signed in to for its AI, with its windows. Nothing when
/// there is no reading.
class AccountRow extends StatelessWidget {
  const AccountRow(this.runtime, {super.key, this.padding, this.stacked = false});
  final bool stacked;
  final String? runtime;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) => AccountsWatch(
        child: ValueListenableBuilder(
          valueListenable: accountsNow,
          builder: (context, all, _) {
            final provider = runtime == 'claude-code' ? 'claude' : runtime;
            final r = all[AppScope.of(context).active?.id]?.where((r) => r.provider == provider).firstOrNull;
            if (r == null) return const SizedBox.shrink();
            final value = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (r.email case final email?) AccountName(email, style: TextStyle(fontSize: kText)),
              if (!stacked)
                AccountWindows(r)
              else
                // The dock's card: words, one line each, coloured by the usage rule.
                for (final w in r.windows)
                  Text('${w.usedPercent}% of the ${w.window == 'weekly' ? 'weekly' : '5-hour'} limit used, resets in ${w.resetsIn(HostUsageBar.clock())}',
                      style: metaText(context, size: kSmall, color: usageColor(w, HostUsageBar.clock(), Tokens.of(context)))),
            ]);
            return padding == null ? DetailRow('Account', value) : DetailRow('Account', value, padding: padding!, stacked: stacked, divider: stacked);
          },
        ),
      );
}
