import 'package:flutter/material.dart';

import '../data/usage_rings.dart';
import '../data/host_store.dart' show isDesktop;
import '../models.dart' show Host;
import 'common.dart' show appNow, debugClock;
import 'progress_bar.dart' show ProgressBar;
import 'theme.dart';

/// True under a pinned test clock: times then print in UTC, so a golden reads the same in every time zone.
bool get usageClockPinned => debugClock != null;

/// How much is used, in [percent], as one colour for every usage number and bar (account windows, context, seat and sidebar rows):
/// neutral grey (`muted`) under 60, warning amber (`waitDot`) from 60, red (`removed`) from 80. The colour says only how much is used.
Color usedColor(num percent, Tokens k) => percent >= 80 ? k.removed : (percent >= 60 ? k.waitDot : k.muted);

/// Context used: [usedColor]; the % text is bolder from 60 ([contextWeight]).
Color contextColor(double percent, Tokens k) => usedColor(percent, k);

/// An account window's bar and percent: [usedColor], faint when the reading is old.
Color usageColor(UsageReading w, DateTime now, Tokens k) => w.stale(now) ? k.faint : usedColor(w.usedPercent, k);

/// One window in words, for a tooltip and a screen reader (which hear neither the colour nor the tick):
/// '5h 71%, 11% ahead of pace, resets in 1h 48m'. Within 2 points of even use it is on pace.
String usageSays(UsageReading w, DateTime now) {
  final ahead = w.ahead(now);
  final pace = ahead > 2 ? '$ahead% ahead of pace' : (ahead < -2 ? '${-ahead}% under pace' : 'on pace');
  if (w.sinceReset(now)) return '${w.label}: no reading since reset';
  return '${w.label} ${w.usedPercent}%, $pace, resets in ${w.resetsIn(now)}${w.stale(now) ? ', old reading' : ''}';
}

/// The % text of context in use: bolder from 60.
FontWeight? contextWeight(double percent) => percent >= 60 ? FontWeight.w700 : null;

/// What red means, in words, where a row has the room.
const compactsSoon = 'compacts soon';

/// A thin bar for one window of [host]'s usage ([UsageWindow] names: `five_hour`, `weekly`), drawn like the
/// strip's: grey, amber from 60, red from 80, a tick at the pace. With several providers or sub-hosts it shows
/// the highest; with no reading for the window, nothing.
class HostUsageBar extends StatelessWidget {
  const HostUsageBar({super.key, required this.host, this.window = weekly, this.topGap = 0, this.asRow = false, this.now});
  static const fiveHour = 'five_hour';
  static const weekly = 'weekly';
  final Host host;
  final String window;

  /// Space above the bar, only when it draws one (or keeps its place, see [asRow]).
  final double topGap;

  /// A [rowHeight] row with the window's tiny label ("5h", "week") left of the bar, which keeps its space
  /// when there is no reading, so a header holding two rows never changes height.
  final bool asRow;
  static const rowHeight = 14.0;

  /// Fixed clock (tests, goldens).
  final DateTime? now;

  /// [host]'s [window] reading with its ring, or null with none: a fresh reading beats a stale one, then the
  /// highest wins (a stale 90% doesn't beat a fresh 40%).
  static (UsageRing, UsageReading)? _of(Host host, String window, [DateTime? now, String? provider]) {
    final t = now ?? appNow();
    final all = [
      for (final ring in UsageRing.from([
        for (final r in usageNow.value)
          if (r.$1.id == host.id) r
      ]))
        if (provider == null || ring.provider == provider)
          for (final w in ring.windows)
          if (w.window == window) (ring, w),
    ];
    if (all.isEmpty) return null;
    return all.reduce((a, b) {
      final (sa, sb) = (a.$2.stale(t), b.$2.stale(t));
      return sa != sb ? (sa ? b : a) : (b.$2.usedPercent > a.$2.usedPercent ? b : a);
    });
  }

  /// The clock the bars read: fixed in tests and goldens.
  static DateTime clock() => appNow();

  /// "Claude 5-hour usage 31%" / "Claude 7-day usage 62%": what a bar says to a screen reader, for rows that read it themselves.
  static String? labelFor(Host host, String window, [DateTime? now]) {
    final r = _of(host, window, now);
    return r == null ? null : '${r.$1.providerLabel} ${window == fiveHour ? '5-hour' : '7-day'} usage ${r.$2.usedPercent}%';
  }

  /// The 5-hour then the 7-day words, for the bars that have a reading.
  static List<String> labelsFor(Host host) => [
        for (final w in const [fiveHour, weekly])
          if (labelFor(host, w) case final l?) l,
      ];

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: usageNow,
        builder: (context, readings, _) {
          final found = _of(host, window, now);
          if (found == null) {
            return asRow ? SizedBox(height: topGap + rowHeight) : const SizedBox.shrink();
          }
          final w = found.$2;
          final t = now ?? appNow();
          final k = Tokens.of(context);
          final bar = ProgressBar(
            value: w.usedPercent / 100,
            tick: w.pace(t),
            color: usageColor(w, t, k),
            tickColor: w.stale(t) ? k.faint : k.ink,
            track: k.border,
            height: 4,
          );
          return Padding(
            padding: EdgeInsets.only(top: topGap),
            child: Semantics(
              label: labelFor(host, window, now),
              excludeSemantics: true,
              child: asRow
                  ? SizedBox(
                      height: rowHeight,
                      child: Row(children: [
                        SizedBox(
                            width: 30,
                            child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(w.label, maxLines: 1, style: TextStyle(fontSize: 11, color: k.muted)))),
                        const SizedBox(width: 6),
                        Expanded(child: bar),
                      ]),
                    )
                  : bar,
            ),
          );
        },
      );
}

/// What the top bar says on hover or tap, one line per window with a reading: the strip's words (usageSays).
String? _barWords(Host host, DateTime now) {
  final lines = [
    for (final window in const [HostUsageBar.fiveHour, HostUsageBar.weekly])
      if (HostUsageBar._of(host, window, now) case (final ring, final w)?) '${ring.providerLabel} ${usageSays(w, now)}',
  ];
  return lines.isEmpty ? null : lines.join('\n');
}

/// A thin bar across the top of the window, under the title bar (a phone: under its status bar): the 5-hour window's fill in the usage
/// colours, from the one source the strip reads ([usageNow]). Hover or tap says both windows. No reading: no bar at all; a window
/// that has reset since: its empty track, never the old number. [child] sits below it.
class UsageTopBar extends StatefulWidget {
  const UsageTopBar({super.key, required this.host, required this.child});
  final Host? host;
  final Widget child;
  static const height = 3.0;

  /// A finger's long press anywhere in this much of the top (the bar itself is [height] tall): a tap would take the top bar's buttons.
  static const touchHeight = 24.0;

  @override
  State<UsageTopBar> createState() => _UsageTopBarState();
}

class _UsageTopBarState extends State<UsageTopBar> {
  final _tip = GlobalKey<TooltipState>();

  @override
  Widget build(BuildContext context) {
    final host = widget.host, child = widget.child;
    const height = UsageTopBar.height;
    return ValueListenableBuilder(
        valueListenable: usageNow,
        builder: (context, _, __) {
          final now = appNow();
          // A bar needs the 5-hour window: with only the week's reading there is none to draw.
          final w = host == null ? null : HostUsageBar._of(host, HostUsageBar.fiveHour, now)?.$2;
          final words = w == null ? null : _barWords(host!, now);
          final k = Tokens.of(context);
          final fill = w == null || w.stale(now) ? 0.0 : w.usedPercent / 100;
          // One tree whether or not there is a bar, so the child (the whole app's navigator) is never remounted when a reading arrives.
          return Column(children: [
            if (words == null)
              const SizedBox.shrink()
            else
              SafeArea(
                bottom: false,
                child: Semantics(
                  label: words.replaceAll('\n', '. '),
                  child: Tooltip(
                    key: _tip,
                    message: words,
                    triggerMode: TooltipTriggerMode.tap,
                    child: SizedBox(
                      height: height,
                      child: Stack(fit: StackFit.expand, children: [
                        ColoredBox(color: k.border),
                        if (fill > 0)
                          FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: fill.clamp(0.0, 1.0), child: ColoredBox(color: usageColor(w!, now, k))),
                      ]),
                    ),
                  ),
                ),
              ),
            // The bar took the status bar's room: what is below does not take it again.
            Expanded(
              child: Stack(fit: StackFit.expand, children: [
                MediaQuery.removePadding(context: context, removeTop: words != null, child: child),
                // Over the top bar's own buttons, so only a long press (they take taps): translucent, so their taps still reach them.
                if (words != null && !isDesktop)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: UsageTopBar.touchHeight - height,
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onLongPress: () => _tip.currentState?.ensureTooltipVisible(),
                    ),
                  ),
              ]),
            ),
          ]);
        },
      );
  }
}

/// The 5-hour and week bars of one host, as rows with their labels, one above the other. Both rows are there
/// when the host has any reading (so the height never depends on which), none when it has none.
class HostUsageBars extends StatelessWidget {
  const HostUsageBars({super.key, required this.host, this.now});
  static const minWidth = 120.0;
  final Host host;
  final DateTime? now;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: usageNow,
        builder: (context, readings, _) => HostUsageBar.labelsFor(host).isEmpty
            ? const SizedBox.shrink()
            // 120 wide at least: next to a short count line ('1 project') each bar is still about 84.
            : ConstrainedBox(
                constraints: const BoxConstraints(minWidth: minWidth),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  HostUsageBar(host: host, window: HostUsageBar.fiveHour, topGap: 3, asRow: true, now: now),
                  HostUsageBar(host: host, topGap: 3, asRow: true, now: now),
                ]),
              ),
      );
}

/// An account's usage as one compact line, '5h ▮▮▮ 71%  wk ▮▮ 34%': [usageColor] bars with a pace tick, the resets in a
/// tooltip. The one account bar: every place that shows account usage draws it with this.
class HostUsageLine extends StatelessWidget {
  const HostUsageLine({super.key, required this.readings});
  final List<UsageReading> readings;

  @override
  Widget build(BuildContext context) => Builder(
        builder: (context) {
          final k = Tokens.of(context);
          final now = HostUsageBar.clock();
          if (readings.isEmpty) return const SizedBox.shrink();
          return Semantics(
            label: [for (final w in readings) usageSays(w, now)].join('; '),
            excludeSemantics: true,
            child: Tooltip(
            message: [for (final w in readings) usageSays(w, now)].join('\n'),
            excludeFromSemantics: true,
            child: Row(children: [
              for (final (i, w) in readings.indexed) ...[
                if (i > 0) const SizedBox(width: 10),
                Text(w.label == 'week' ? 'wk' : w.label, style: metaText(context, color: w.stale(now) ? k.faint : k.muted)),
                const SizedBox(width: 5),
                Expanded(
                  child: ProgressBar(
                      value: w.usedPercent / 100,
                      color: usageColor(w, now, k),
                      track: k.border,
                      tick: w.pace(now),
                      tickColor: w.stale(now) ? k.faint : k.ink,
                      height: 3,
                      boxHeight: 9),
                ),
                const SizedBox(width: 5),
                Text('${w.usedPercent}%',
                    style: metaText(context, color: usageColor(w, now, k))
                        .copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
              ],
            ]),
          ));
        },
      );
}
