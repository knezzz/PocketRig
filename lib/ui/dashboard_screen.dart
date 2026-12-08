import 'package:flutter/material.dart';

import '../data/fleet.dart';
import '../data/usage_rings.dart';
import '../main.dart';
import '../models.dart';
import 'common.dart';
import 'desktop_shell.dart' show detailNavigator;
import 'host_color.dart';
import 'kit.dart';
import 'loose_agent_screen.dart';
import 'page_column.dart';
import 'progress_bar.dart';
import 'project_tally.dart';
import 'rig/seats_tab.dart' show seatTask;
import 'rigs_home.dart' show looseTier, seatRowLabel, seatTier;
import 'chat_screen.dart' show seatScreen;
import 'theme.dart';
import 'status_shape.dart';
import 'usage_strip.dart' show HostUsageBar, paceColor;

/// Under this width the page is the phone's: the rows drop the rig and host, and the list stops at [phoneRows].
const dashboardCompactWidth = 560.0;
const phoneRows = 6;

/// The Dashboard: every active agent on every host in one list (needs you first), then each host's usage limits now. Only what
/// the app already reads: the host feeds ([Fleet.seatActive], [looseActive]) and `/api/provider/status` ([usageNow]).
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key, this.onRigsHome});

  /// The phone list's '+ N more' row: opens the Rigs home, which lists them all.
  final VoidCallback? onRigsHome;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

/// One active agent's row, with what orders it: its tier (0 needs you … 3 idle), then the host and list order.
typedef _Entry = ({int tier, Widget Function(bool compact) row});

class _DashboardScreenState extends State<DashboardScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && usageNow.stale) usageNow.fetch(AppScope.read(context).hosts).catchError((_) {});
    });
  }

  List<_Entry> _entries(BuildContext context, List<Host> hosts) {
    final several = hosts.length > 1;
    final out = <_Entry>[];
    for (final host in hosts) {
      final feed = fleet.feedFor(host);
      // Offline: a failed poll keeps the last lists, which are not live; the host's note says so instead (the sidebar's rule).
      if (feed.error != null) continue;
      // Where the agent runs: its rig (or no rig), and the host when there are several.
      String where(String rig) => several ? '$rig · ${host.name}' : rig;
      for (final r in feed.rigs) {
        if (r.rig.status == 'stopped') continue;
        for (final s in r.seats) {
          if (!s.isAgent || !Fleet.seatActive(s)) continue;
          out.add((
            tier: seatTier(s),
            row: (compact) => AgentRow(
                  name: s.logicalId,
                  status: Status.of(s.state),
                  runtime: s.runtime,
                  needsYou: s.state == SeatState.needsYou,
                  extra: compact ? null : where(host.rigLabel(r.rig.name)),
                  task: seatTask(s),
                  age: s.lastActivityAt == null ? null : ago(s.lastActivityAt),
                  context: s.contextUsedPercent,
                  openLabel: seatRowLabel(s),
                  onTap: () {
                    useHost(context, host);
                    detailNavigator(context).push(MaterialPageRoute(builder: (_) => seatScreen(r.rig.name, s)));
                  },
                ),
          ));
        }
      }
      for (final a in feed.loose) {
        if (!looseActive(host, a)) continue;
        final state = looseState(host, a);
        out.add((
          tier: looseTier(host, a),
          row: (compact) => AgentRow(
                name: a.name,
                status: Status.of(state),
                runtime: a.runtime,
                needsYou: state == SeatState.needsYou,
                extra: compact ? null : where('no team'),
                task: looseStatus(a, null, jobsOfLoose(host, a), subagentsWaitingOf(host, a)),
                age: a.lastActivityAt == null ? null : ago(a.lastActivityAt),
                onTap: () {
                  useHost(context, host);
                  openLooseAgent(detailNavigator(context), a, feed.rigs);
                },
              ),
        ));
      }
    }
    // Needs you first, then working, then on a shell; within a tier the hosts' and lists' order (a stable sort).
    final order = [for (final (i, e) in out.indexed) (i, e)]..sort((a, b) => a.$2.tier != b.$2.tier ? a.$2.tier - b.$2.tier : a.$1 - b.$1);
    return [for (final e in order) e.$2];
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final k = Tokens.of(context);
    fleet.sync(store.hosts);
    return Scaffold(
      body: ListenableBuilder(
        listenable: Listenable.merge([fleet, usageNow, for (final h in store.hosts) fleet.feedFor(h)]),
        builder: (context, _) {
          final hosts = liveHostsFirst(store.hosts);
          final entries = _entries(context, hosts);
          // The sidebar's and the Rigs home's number (agents, action items and structured questions), for the hosts listed.
          final needs = [for (final h in hosts) if (fleet.feedFor(h).error == null) hostActiveCounts(h).needs].fold(0, (a, b) => a + b);
          return LayoutBuilder(builder: (context, box) {
            final compact = box.maxWidth < dashboardCompactWidth;
            final shown = compact && entries.length > phoneRows ? entries.sublist(0, phoneRows) : entries;
            final more = entries.length - shown.length;
            final offline = [for (final h in hosts) if (fleet.feedFor(h).error != null) h];
            final count = [
              '${entries.length} active',
              if (!compact && hosts.length > 1) 'on ${hosts.length} computers',
            ].join(' ');
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              PageHeader(
                title: 'Dashboard',
                inColumn: true,
                subtitle: Text([count, if (needs > 0) '$needs need you'].join(' · '), style: mono(context, size: kSmall, color: k.muted)),
              ),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () => Future.wait([
                    for (final h in hosts) fleet.feedFor(h).refresh(scan: true),
                    usageNow.fetch(store.hosts).catchError((_) {}),
                  ]),
                  child: PageColumn(
                    child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
                      const SectionLabel('Active agents'),
                      if (entries.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text('No active agents', style: TextStyle(fontSize: kText, color: k.muted)),
                        )
                      else
                        BorderedList(children: [
                          for (final e in shown) e.row(compact),
                          if (more > 0)
                            AgentRow(
                              name: '+ $more more · Teams',
                              status: Status.idle,
                              noIcon: true,
                              openLabel: '$more more active agents, on the Teams page',
                              onTap: widget.onRigsHome,
                            ),
                        ]),
                      for (final h in offline)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text('${h.name} is offline: its agents are not listed', style: TextStyle(fontSize: kSmall, color: k.muted)),
                        ),
                      const SizedBox(height: 22),
                      const SectionLabel('Limits now'),
                      // Half the column on a wide window (the mock's left column); the phone's full width.
                      Align(
                        alignment: Alignment.centerLeft,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: compact ? double.infinity : 420),
                          child: _Limits(hosts: hosts),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
            ]);
          });
        },
      ),
    );
  }
}

/// Each host's usage windows now, per provider: '5h' and 'week', a bar in the pace colour with a tick at even pace, and the %.
/// A host with no reading says so.
class _Limits extends StatelessWidget {
  const _Limits({required this.hosts});
  final List<Host> hosts;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final now = HostUsageBar.clock();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final h in hosts) ...[
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 4),
          child: Row(children: [
            Container(width: 8, height: 8, decoration: BoxDecoration(color: hostTextColor(h, k), borderRadius: BorderRadius.circular(2))),
            const SizedBox(width: 8),
            Expanded(child: Text(h.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600))),
            if (_rings(h).expand((r) => r.windows).where((w) => w.window == 'five_hour').firstOrNull case final w?)
              Text('5h resets ${w.resetsIn(now)}', style: mono(context, size: kSmall, color: k.muted)),
          ]),
        ),
        if (_rings(h).isEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 16, bottom: 6),
            child: Text('No usage reading', style: TextStyle(fontSize: kSmall, color: k.muted)),
          ),
        for (final ring in _rings(h))
          for (final w in ring.windows)
            Semantics(
              label: '${ring.providerLabel} ${w.label} usage ${w.usedPercent}%, resets in ${w.resetsIn(now)}',
              excludeSemantics: true,
              child: Padding(
                padding: const EdgeInsets.only(left: 16, bottom: 4),
                child: Row(children: [
                  SizedBox(
                      width: 92,
                      child: Text('${ring.providerLabel} ${w.label}',
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kSmall, color: w.stale(now) ? k.faint : k.muted))),
                  Expanded(
                    child: ProgressBar(
                        value: w.usedPercent / 100,
                        color: w.stale(now) ? k.faint : paceColor(w.ahead(now), k),
                        track: k.border,
                        tick: w.pace(now),
                        tickColor: w.stale(now) ? k.faint : k.ink,
                        height: 4,
                        boxHeight: 10),
                  ),
                  SizedBox(
                    width: 40,
                    child: Text('${w.usedPercent}%',
                        textAlign: TextAlign.right,
                        style: mono(context, size: kSmall, color: w.stale(now) ? k.faint : paceColor(w.ahead(now), k))
                            .copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                  ),
                ]),
              ),
            ),
      ],
    ]);
  }

  /// [host]'s rings (one per provider), Claude first.
  static List<UsageRing> _rings(Host host) => UsageRing.from([
        for (final r in usageNow.value)
          if (r.$1.id == host.id) r
      ])
        ..sort((a, b) => a.provider == 'claude' ? -1 : (b.provider == 'claude' ? 1 : a.provider.compareTo(b.provider)));
}
