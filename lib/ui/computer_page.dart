import 'dart:async';

import 'package:flutter/material.dart';

import '../data/fleet.dart';
import '../data/host_stats.dart';
import '../models.dart';
import 'desktop_shell.dart' show computerPanel, panelShows, showsInPanel;
import 'hosts/host_editor.dart';
import 'hosts/host_state_tile.dart' show HostStateTile;
import '../clock.dart';
import 'common.dart' show agoPhrase;
import 'kit.dart';
import 'plugins_screen.dart';
import 'rig/overview_tab.dart' show CountTile;
import 'schedules.dart';
import 'sparkline.dart';
import 'tab_strip.dart';
import 'theme.dart';
import 'usage_screen.dart';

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
    showsInPanel(context, _panelKey); // the sidebar row of this computer lights
    return Scaffold(
      body: Column(children: [
        PageHeader(
          titleIcon: const Icon(Icons.computer_outlined, size: 22),
          title: host.name,
          bottom: Text(host.address, style: metaText(context, color: Tokens.of(context).muted)),
        ),
        TabStrip<ComputerTab>(
          values: ComputerTab.values,
          labels: [for (final t in ComputerTab.values) _labels[t]!],
          selected: _tab,
          onChanged: (t) => setState(() => _tab = t),
          semanticLabel: 'Computer views',
          flush: true,
          inset: 20,
          tabPadding: 8,
        ),
        Expanded(
          child: switch (_tab) {
            ComputerTab.overview => ComputerOverview(host: host, feed: feed, sampler: widget.sampler),
            ComputerTab.settings => Column(children: [
              HostStateTile(key: ValueKey('state-${host.id}'), host: host),
              Expanded(child: HostEditor(key: ValueKey(host.id), host: host)),
            ]),
            ComputerTab.usage => const UsageScreen(embedded: true),
            ComputerTab.schedules => ListView(padding: const EdgeInsets.fromLTRB(20, 12, 20, 28), children: [SchedulesSection(host: host)]),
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
    if (!mounted || !windowActive.value || !TickerMode.of(context)) return; // only while this page shows and the app is in front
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
        final needs = seats.where((s) => s.state == SeatState.needsYou).length;
        String gb(int b) => b >= 1 << 40 ? '${(b / (1 << 40)).toStringAsFixed(1)} TB' : '${(b / (1 << 30)).toStringAsFixed(b >= 10 * (1 << 30) ? 0 : 1)} GB';
        Widget metric(String title, String? big, String? small, double? Function(HostSample) v, {double max = 100}) => _Metric(
              title: title,
              big: big,
              small: small,
              greyed: !fresh,
              chart: Sparkline(samples: samples, value: v, span: _span, now: now, color: fresh ? k.accent : k.faint, max: max),
            );
        final l = last;
        return ListView(padding: const EdgeInsets.fromLTRB(20, 12, 20, 28), children: [
          Row(children: [
            CountTile('Agents', '${seats.length}'),
            const SizedBox(width: 8),
            CountTile('Working', '$working', color: working > 0 ? k.added : null),
            const SizedBox(width: 8),
            CountTile('Need you', '$needs', color: needs > 0 ? k.wait : null, highlight: needs > 0),
            const SizedBox(width: 8),
            CountTile('Teams', '${widget.feed.rigs.length}'),
            const SizedBox(width: 8),
            CountTile('Shells', '${widget.feed.shells.length}'),
          ]),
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
            final cols = box.maxWidth >= 640 ? 4 : 2;
            final w = (box.maxWidth - 12 * (cols - 1) - 0.5) / cols;
            return Wrap(spacing: 12, runSpacing: 12, children: [
            metric('Memory', l == null ? null : '${(100 * l.memUsed / l.memTotal).round()}%', l == null ? null : '${gb(l.memUsed)} of ${gb(l.memTotal)}',
                (s) => 100 * s.memUsed / s.memTotal),
            metric('Storage', l == null ? null : '${(100 * l.diskUsed / l.diskTotal).round()}%', l == null ? null : '${gb(l.diskTotal - l.diskUsed)} free of ${gb(l.diskTotal)}',
                (s) => 100 * s.diskUsed / s.diskTotal),
            metric('CPU', l?.cpu == null ? null : '${l!.cpu!.round()}%', l?.cores == null ? null : '${l!.cores} cores', (s) => s.cpu),
            metric('Load', l?.load == null ? null : l!.load!.toStringAsFixed(2), l?.cores == null ? null : 'per ${l!.cores} cores', (s) => s.load,
                max: (l?.cores ?? 4).toDouble()),
            ].map((m) => SizedBox(width: w, child: m)).toList());
          }),
        ]);
      },
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.title, required this.big, required this.small, required this.greyed, required this.chart});
  final String title;
  final String? big, small;
  final bool greyed;
  final Widget chart;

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
            Text(big ?? '—', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600, color: greyed ? k.muted : k.ink)),
            if (small != null) Text(small!, style: metaText(context, color: k.muted)),
            const SizedBox(height: 10),
            SizedBox(height: 44, width: double.infinity, child: chart),
          ]),
        ),
    );
  }
}
