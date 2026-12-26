import 'package:flutter/material.dart';

import '../data/accounts.dart';
import '../main.dart';
import 'detail_row.dart';
import 'theme.dart';
import 'usage_strip.dart' show HostUsageBar, HostUsageLine, usageColor;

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
