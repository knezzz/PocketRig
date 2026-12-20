import 'main_agent.dart' show MainMarkOfSeat;
import 'questions_tab.dart' show activeFeedOf, statusOf;
import '../data/home_order.dart' show stableOrder;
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
import 'project_actions.dart' show projectNameOf;
import 'project_tally.dart';
import 'rig/seats_tab.dart' show seatTask;
import 'rigs_home.dart' show seatRowLabel;
import 'chat_screen.dart' show seatScreen;
import 'theme.dart';
import 'status_shape.dart';
import 'usage_strip.dart' show HostUsageBar, usageColor;

/// Under this width the page is the phone's: the list stops at [phoneRows].
const dashboardCompactWidth = 560.0;
const phoneRows = 6;

/// The Dashboard: every running agent on every host in one list (a row leaves only when its agent stops; its state is on the row),
/// then each host's usage limits now. Only what the app already reads: the host feeds ([Fleet.seatRunning]) and `/api/provider/status` ([usageNow]).
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key, this.onRigsHome});

  /// The phone list's '+ N more' row: opens the Rigs home, which lists them all.
  final VoidCallback? onRigsHome;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

/// One running agent's row, with what orders it: its host, then the main agent first, then its name.
typedef _Entry = ({String name, bool main, Widget row});

class _DashboardScreenState extends State<DashboardScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && usageNow.stale) usageNow.fetch(AppScope.read(context).hosts).catchError((_) {});
    });
  }

  List<_Entry> _entries(BuildContext context, List<Host> hosts) {
    final out = <_Entry>[];
    for (final host in hosts) {
      final start = out.length;
      final feed = fleet.feedFor(host);
      // Offline: a failed poll keeps the last lists, which are not live; the host's note says so instead (the sidebar's rule).
      if (feed.error != null) continue;
      for (final r in feed.rigs) {
        if (r.rig.status == 'stopped') continue;
        for (final s in r.seats) {
          if (!Fleet.seatRunning(s)) continue;
          out.add((
            name: s.logicalId,
            main: s.isMain,
            row: AgentRow(
                  name: s.logicalId,
                  mainMark: MainMarkOfSeat(s),
                  status: statusOf(s, activeFeedOf(context)),
                  runtime: s.runtime,
                  needsYou: statusOf(s, activeFeedOf(context)) == Status.needsYou,
                  stateInLogo: true,
                  place: (project: r.primaryCwd == null ? null : projectNameOf(r.primaryCwd!), team: host.rigLabel(r.rig.name), computer: host.name),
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
        final state = looseState(host, a);
        out.add((
          name: a.name,
          main: false,
          row: AgentRow(
                name: a.name,
                status: Status.of(state),
                runtime: a.runtime,
                needsYou: state == SeatState.needsYou,
                stateInLogo: true,
                place: (project: a.project, team: null, computer: host.name),
                task: looseStatus(a, null, jobsOfLoose(host, a), subagentsWaitingOf(host, a), looseGone(host, a)),
                age: a.lastActivityAt == null ? null : ago(a.lastActivityAt),
                onTap: () {
                  useHost(context, host);
                  openLooseAgent(detailNavigator(context), a, feed.rigs);
                },
              ),
        ));
      }
      out.replaceRange(start, out.length, stableOrder(out.sublist(start), name: (e) => e.name, main: (e) => e.main));
    }
    return out;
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
              '${entries.length} ${entries.length == 1 ? 'agent' : 'agents'}',
              if (!compact && hosts.length > 1) 'on ${hosts.length} computers',
            ].join(' ');
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              PageHeader(
                title: 'Dashboard',
                inColumn: true,
                subtitle: Text([count, if (needs > 0) '$needs need you'].join(' · '), style: metaText(context, color: k.muted)),
              ),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () => Future.wait([
                    for (final h in hosts) fleet.feedFor(h).refresh(scan: true),
                    usageNow.fetch(store.hosts).catchError((_) {}),
                  ]),
                  child: PageColumn(
                    child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
                      const SectionLabel('Agents'),
                      if (entries.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text('No agents', style: TextStyle(fontSize: kText, color: k.muted)),
                        )
                      else
                        BorderedList(children: [
                          for (final e in shown) e.row,
                          if (more > 0)
                            AgentRow(
                              name: '+ $more more · Teams',
                              status: Status.idle,
                              noIcon: true,
                              openLabel: '$more more agents, on the Teams page',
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

/// Each host's usage windows now, per provider: '5h' and 'week', a bar in the used colour (grey, amber from 60, red from 80) with a tick at even pace, and the %.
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
              Text('5h resets ${w.resetsIn(now)}', style: metaText(context, color: k.muted)),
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
                        color: usageColor(w, now, k),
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
                        style: metaText(context, color: usageColor(w, now, k))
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
