import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/material.dart';

import '../data/fleet.dart';
import '../data/host_store.dart' show isDesktop;
import 'page_column.dart' show pagePadding;
import '../data/host_stats.dart';
import '../data/accounts.dart' show accountsNow;
import '../main.dart' show AppScope;
import '../models.dart';
import 'desktop_shell.dart' show computerPanel, panelShows, showsInPanel;
import 'host_actions.dart' show showHostActions;
import 'hosts/host_editor.dart';
import 'host_color.dart' show hostColor;
import 'hosts/host_state_tile.dart' show HostStateTile, runningTeams;
import 'account_lines.dart' show AccountsWatch;
import 'usage_strip.dart' show HostUsageBar, usageColor, usedColor;
import '../clock.dart';
import 'common.dart' show agoPhrase;
import 'kit.dart';
import 'plugins_screen.dart';
import 'rig/overview_tab.dart' show CountTile;
import 'schedules.dart';
import 'progress_bar.dart';
import 'sparkline.dart';
import 'tab_strip.dart';
import 'theme.dart';
import 'usage_screen.dart' show UsageScreen, accountBlocks, providerName;

enum ComputerTab { overview, settings, usage, schedules, plugins }

/// One computer: Overview (its agents, memory, disk, CPU and load with trends), Settings (the host editor), Usage, Schedules and
/// Plugins. The tabs are the screens that were spread around the app, shown here for this computer.
class ComputerPage extends StatefulWidget {
  const ComputerPage({super.key, required this.host, this.tab = ComputerTab.overview, this.sampler});
  final Host host;
  final ComputerTab tab;

  /// Reads the numbers for the live refresh (tests give their own).
  final HostSampler? sampler;

  @override
  State<ComputerPage> createState() => _ComputerPageState();
}

class _ComputerPageState extends State<ComputerPage> {
  late ComputerTab _tab = widget.tab;

  String get _panelKey => '$computerPanel${widget.host.id}';

  @override
  void dispose() {
    final key = _panelKey;
    // Back to what was under it: the sidebar's own selection shows again.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (panelShows.value == key) panelShows.value = null;
    });
    super.dispose();
  }

  static const _labels = {
    ComputerTab.overview: 'Overview',
    ComputerTab.settings: 'Settings',
    ComputerTab.usage: 'Usage',
    ComputerTab.schedules: 'Schedules',
    ComputerTab.plugins: 'Plugins',
  };

  @override
  Widget build(BuildContext context) {
    final host = widget.host;
    final feed = fleet.feedFor(host);
    final narrow = MediaQuery.sizeOf(context).width < 360;
    showsInPanel(context, _panelKey); // the sidebar row of this computer lights
    return Scaffold(
      body: Column(children: [
        PageHeader(
          // The computer's own colour tile, the one the sidebar shows.
          titleIcon: Container(width: 22, height: 22, decoration: BoxDecoration(color: hostColor(host, Tokens.of(context)), borderRadius: BorderRadius.circular(5))),
          title: host.name,
          bottom: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            HostStateTile(key: ValueKey('state-${host.id}'), host: host, compact: true),
            TabStrip<ComputerTab>(
              values: ComputerTab.values,
              labels: [for (final t in ComputerTab.values) _labels[t]!],
              selected: _tab,
              onChanged: (t) => setState(() => _tab = t),
              semanticLabel: 'Computer views',
              flush: true,
              hairline: false,
              inset: narrow ? 12 : 20,
              // Five tabs share a 320 phone: 13 px and tight, like the rig page's.
              tabPadding: narrow ? 3 : 8,
              labelSize: narrow ? 13 : null,
            ),
          ]),
          endsWithTabs: true,
          // Rescan, Restore stopped teams: the same host actions as the computers list's ⋯.
          actions: [IconButton(tooltip: 'More for ${host.name}', onPressed: () => showHostActions(context, host, schedules: false), icon: const Icon(Icons.more_horiz, size: 20))],
        ),
        Expanded(
          child: switch (_tab) {
            ComputerTab.overview => ComputerOverview(host: host, feed: feed, sampler: widget.sampler),
            ComputerTab.settings => HostEditor(key: ValueKey(host.id), host: host, embedded: true),
            ComputerTab.usage => const UsageScreen(embedded: true),
            ComputerTab.schedules => ListView(padding: pagePadding(), children: [SchedulesSection(host: host)]),
            ComputerTab.plugins => PluginsScreen(forHost: host, embedded: true),
          },
        ),
      ]),
    );
  }
}

enum _Range { hour, day, week }

/// The Overview tab: the agents on this computer from the feed, and memory, storage, CPU and load, each with its trend from
/// the samples [hostStats] keeps. The numbers refresh every 45 s while this tab shows and the app is in front (not stored: the
/// sampler keeps one point per 5 minutes). A computer that does not answer shows its last numbers greyed with the time.
class ComputerOverview extends StatefulWidget {
  const ComputerOverview({super.key, required this.host, required this.feed, this.sampler});
  final Host host;
  final HostFeed feed;
  final HostSampler? sampler;

  @override
  State<ComputerOverview> createState() => _ComputerOverviewState();
}

class _ComputerOverviewState extends State<ComputerOverview> {
  _Range _range = _Range.hour;
  HostSample? _live;
  Timer? _timer;
  late final _sampler = widget.sampler ?? HostSampler(hostStats, () => const []);
  static const _every = Duration(seconds: 45);

  @override
  void initState() {
    super.initState();
    hostStats.load(widget.host);
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
    _timer = Timer.periodic(_every, (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (!mounted || !windowActive.value || !TickerMode.valuesOf(context).enabled) return; // only while this page shows and the app is in front
    final s = await _sampler.live(widget.host);
    if (mounted) setState(() => _live = s ?? _live);
  }

  Duration get _span => switch (_range) { _Range.hour => const Duration(hours: 1), _Range.day => const Duration(days: 1), _Range.week => const Duration(days: 7) };

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final now = appNow().toUtc();
    return ListenableBuilder(
      listenable: Listenable.merge([hostStats.changed, widget.feed]),
      builder: (context, _) {
        final samples = hostStats.samples(widget.host);
        final last = _live ?? samples.lastOrNull;
        final fresh = last != null && now.difference(last.at) < const Duration(minutes: 12);
        final seats = [for (final r in widget.feed.rigs) ...r.seats.where((s) => s.isAgent && s.state != SeatState.stopped)];
        final working = seats.where((s) => s.state == SeatState.working).length;
        final needs = seats.where((s) => widget.feed.waits.seat(s)).length;
        String gb(int b) => b >= 1 << 40 ? '${(b / (1 << 40)).toStringAsFixed(1)} TB' : '${(b / (1 << 30)).toStringAsFixed(b >= 10 * (1 << 30) ? 0 : 1)} GB';
        final l = last;
        // One metric: the number and the bar in the usage colours (grey under 60, amber from 60, red from 80), the line grey with a dot of the level.
        Widget metric(String title, String? big, String? small, double? pct, double? Function(HostSample) v) {
          final level = pct == null || !fresh ? k.muted : usedColor(pct, k);
          return _Metric(
            title: title,
            big: big,
            small: small,
            color: level,
            percent: pct,
            chart: Sparkline(samples: samples, value: v, span: _span, now: now, color: fresh ? k.muted : k.faint, dot: fresh ? level : k.faint),
          );
        }

        double? pctOf(num? used, num? total) => used == null || total == null || total == 0 ? null : 100 * used / total;
        final loadPct = l?.load == null || l?.cores == null ? null : 100 * l!.load! / l.cores!;
        final cards = <Widget>[
          metric('Memory', l == null ? null : '${(100 * l.memUsed / l.memTotal).round()}%', l == null ? null : '${gb(l.memUsed)} of ${gb(l.memTotal)}', pctOf(l?.memUsed, l?.memTotal),
              (s) => 100 * s.memUsed / s.memTotal),
          metric('Storage', l == null ? null : '${(100 * l.diskUsed / l.diskTotal).round()}%', l == null ? null : '${gb(l.diskUsed)} of ${gb(l.diskTotal)}',
              pctOf(l?.diskUsed, l?.diskTotal), (s) => 100 * s.diskUsed / s.diskTotal),
          metric('CPU', l?.cpu == null ? null : '${l!.cpu!.round()}%', l?.cores == null ? null : '${l!.cores} cores', l?.cpu, (s) => s.cpu),
          metric('Load', l?.load == null ? null : l!.load!.toStringAsFixed(2), l?.cores == null ? null : 'per ${l!.cores} cores', loadPct,
              (s) => s.load == null || s.cores == null ? null : 100 * s.load! / s.cores!),
          _PlanCard(host: widget.host),
        ];
        return ListView(padding: pagePadding(), children: [
          LayoutBuilder(builder: (context, box) {
            // 320 has no room for five tiles in a row at 12 px: two rows.
            final tiles = [
              CountTile('Agents', '${seats.length}', labelSize: 12),
              CountTile('Working', '$working', color: working > 0 ? k.added : null, labelSize: 12),
              CountTile('Need you', '$needs', color: needs > 0 ? k.wait : null, highlight: needs > 0, labelSize: 12),
              CountTile('Teams', '${runningTeams(widget.feed)}', labelSize: 12),
              CountTile('Shells', '${widget.feed.shells.length}', labelSize: 12),
            ];
            Widget row(List<Widget> r, int fill) => Row(children: [
                  for (final (i, t) in r.indexed) ...[if (i > 0) const SizedBox(width: 8), t],
                  for (var i = 0; i < fill; i++) ...[const SizedBox(width: 8), const Expanded(child: SizedBox())],
                ]);
            return box.maxWidth < 360
                ? Column(children: [row(tiles.sublist(0, 3), 0), const SizedBox(height: 8), row(tiles.sublist(3), 1)])
                : row(tiles, 0);
          }),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(
              child: Text(
                fresh || l == null ? (l == null ? 'No readings yet' : 'Now') : 'Offline · last numbers ${agoPhrase(l.at)}',
                style: metaText(context, color: k.muted),
              ),
            ),
            Segmented<_Range>(
              compact: true,
              values: _Range.values,
              labels: const ['Hour', 'Day', 'Week'],
              selected: _range,
              onChanged: (r) => setState(() => _range = r),
              semanticLabel: 'Trend range',
            ),
          ]),
          const SizedBox(height: 10),
          LayoutBuilder(builder: (context, box) {
            // On the Mac the cards fill the width: as many as fit at 300 wide at least (two or more).
            final cols = isDesktop ? max(2, ((box.maxWidth + 12) ~/ 312)) : (box.maxWidth >= 640 ? 3 : 2);
            final w = (box.maxWidth - 12 * (cols - 1) - 0.5) / cols;
            // A row of cards is as tall as its tallest.
            return Column(children: [
              for (var i = 0; i < cards.length; i += cols) ...[
                if (i > 0) const SizedBox(height: 12),
                IntrinsicHeight(
                  child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    for (var j = i; j < i + cols; j++) ...[
                      if (j > i) const SizedBox(width: 12),
                      SizedBox(width: w, child: j < cards.length ? cards[j] : const SizedBox()),
                    ],
                  ]),
                ),
              ],
            ]);
          }),
        ]);
      },
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.title, required this.big, required this.small, required this.color, required this.percent, required this.chart});
  final String title;
  final String? big, small;
  final Color color;
  final double? percent;
  final Widget chart;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return _Card(title: title, children: [
      Text(big ?? '—', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600, color: color)),
      if (small != null) Text(small!, style: metaText(context, color: k.muted)),
      const SizedBox(height: 8),
      ProgressBar(value: ((percent ?? 0) / 100).clamp(0, 1).toDouble(), color: color, track: k.border, height: 3, boxHeight: 5),
      const Spacer(),
      SizedBox(height: 44, width: double.infinity, child: chart),
    ]);
  }
}

/// Plan usage: the accounts this computer's agents use (every account when none is known for it), each with its 5-hour and week bars,
/// from the same readings the sidebar's Usage card and the Usage page show.
class _PlanCard extends StatelessWidget {
  const _PlanCard({required this.host});
  final Host host;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final hosts = AppScope.of(context).hosts;
    return _Card(title: 'Plan usage', children: [
      AccountsWatch(
        child: ValueListenableBuilder(
          valueListenable: accountsNow,
          builder: (context, all, _) {
            var blocks = accountBlocks([host], all);
            if (blocks.isEmpty) blocks = accountBlocks(hosts, all);
            if (blocks.isEmpty) return Text('No reading yet', style: metaText(context, color: k.muted));
            final now = HostUsageBar.clock();
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final b in blocks) ...[
                Text(providerName(b.reading.provider), style: metaText(context, color: k.muted)),
                // One label column, so both bars start at the same x.
                for (final w in b.reading.windows)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(children: [
                      SizedBox(width: 48, child: Text(w.window == 'weekly' ? 'Week' : '5-hour', style: metaText(context, color: k.muted))),
                      Expanded(child: ProgressBar(value: w.usedPercent / 100, color: usageColor(w, now, k), track: k.border, tick: w.pace(now), tickColor: k.ink, height: 3, boxHeight: 9)),
                      const SizedBox(width: 6),
                      Text(w.sinceReset(now) ? 'No reading' : '${w.usedPercent}%', style: metaText(context, color: usageColor(w, now, k)).copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                    ]),
                  ),
              ],
            ]);
          },
        ),
      ),
    ]);
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(color: k.surface, borderRadius: BorderRadius.circular(kCardRadius), border: Border.all(color: k.border)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: metaText(context, color: k.muted)),
          const SizedBox(height: 4),
          ...children,
        ]),
      ),
    );
  }
}
