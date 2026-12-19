import 'project_tile.dart';
import 'recent_screen.dart' show RecentScreen;
import 'dashboard_screen.dart' show DashboardScreen;
import 'home_body.dart';
import 'team_grid.dart';
import 'main_agent.dart' show MainMarkOfSeat;
import 'main_agent_card.dart';
import 'dart:async';

import '../data/projects.dart' show projectGroup;
import 'package:flutter/material.dart';

import '../data/agent_jobs.dart' show AgentJob, capShells;
import '../data/chat_cache.dart' show chatKey;
import '../data/fleet.dart';
import '../data/home_order.dart';
import '../data/accounts.dart' show accountsNow;
import 'account_lines.dart';
import '../main.dart';
import '../models.dart';
import 'app_icon.dart';
import 'common.dart';
import 'desktop_shell.dart';
import 'host_color.dart';
import 'hosts/host_editor.dart' show HostEditor;
import 'kit.dart';
import 'loose_agent_screen.dart';
import 'new_sheet.dart' show NewKind, showNew;
import 'needs_you_banner.dart' show inboxRequests;
import 'page_column.dart';
import 'host_actions.dart' show showHostActions;
import 'project_actions.dart' show openShell, removeFolder, showProjectActions;
import 'project_screen.dart' show ProjectScreen;
import 'project_tally.dart';
import 'rig/seats_tab.dart' show seatTask;
import 'chat_screen.dart' show seatScreen;
import 'shells_screen.dart';
import 'status_shape.dart';
import 'action_rows.dart' show showActionRows;
import 'reveal.dart';
import 'theme.dart';
import 'worktree_chip.dart';
import 'tiles_screen.dart' show rigHome;
import 'questions_tab.dart' show openAsksOf, seatStatusOf;

/// A path as the host's person writes it: `/Users/me/code/app` and `/home/me/code/app` are `~/code/app`.
/// shortcut: the home is read from the path's first two parts (macOS and Linux), not asked of the host; a root user's
/// `/root` is left as it is.
String tildePath(String path) => path.replaceFirst(RegExp(r'^/(Users|home)/[^/]+'), '~');

/// A project's heading: its name and path, as the sidebar lists it (every folder an agent runs in is a project there, pinned
/// or not). Only agents with no folder at all ('(no folder)') are in no known project: named for what they are, with the
/// note 'not a known project'.
({String title, String sub, bool unknown}) projectHeading(Project p) => p.path == '(no folder)'
    ? (title: 'No folder', sub: 'not a known project', unknown: true)
    : (title: p.name, sub: tildePath(p.path), unknown: false);

/// A folded host's number of active agents (needs you, working or on a shell, and structured questions) at the right of its
/// header, in the accent when any needs you: the sidebar's host header and the Rigs home's, one count ([hostActiveCounts]).
class HostActiveCount extends StatelessWidget {
  const HostActiveCount(this.host, {super.key, this.padded = true});
  final Host host;

  /// 6 before it (the Rigs home); the sidebar's NavRow adds its own.
  final bool padded;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final (:needs, :active) = hostActiveCounts(host);
    return Padding(
      padding: EdgeInsets.only(left: padded ? 6 : 0),
      child: Semantics(
        label: '$active active agents${needs > 0 ? ', $needs need you' : ''}',
        excludeSemantics: true,
        child: Text('$active',
            style: metaText(context, color: needs > 0 ? k.wait : k.muted, weight: needs > 0 ? FontWeight.w700 : FontWeight.w500)),
      ),
    );
  }
}

/// The moment the home measures recency against (the idle window, the loose agents' recency): the wall clock, or the one a
/// test pins for [ago], so a slow run cannot tip a fixture's 9-minute-old agent over the 10-minute line.
DateTime homeNow() => debugAgoClock ?? DateTime.now();

/// How urgent a seat is on the Rigs home: 0 needs you, 1 failed or working, 2 on a shell, 3 idle (or stopped).
int seatTier(Seat s) => switch (s.state) {
      SeatState.needsYou => 0,
      SeatState.failed || SeatState.working => 1,
      SeatState.shell => 2,
      SeatState.idle || SeatState.stopped => 3,
    };

/// A rig's tier: its most urgent agent's (0 needs you, 1 working, 2 on a shell, 3 idle); the Rigs home and the sidebar order by it.
int rigTier(RigWithSeats r) {
  final tiers = [for (final s in r.seats) if (s.isAgent && s.state != SeatState.stopped) seatTier(s)];
  return tiers.isEmpty ? 3 : tiers.reduce((a, b) => a < b ? a : b);
}

/// A loose agent's tier, as [seatTier].
int looseTier(Host host, LooseAgent a) => switch (looseState(host, a)) {
      SeatState.needsYou => 0,
      SeatState.working => 1,
      SeatState.shell => 2,
      _ => 3,
    };

/// An agent's row is shown on its card whatever it is doing (idle too: no clock takes it off, so a row never leaves on its own);
/// only a stopped agent folds into '+N idle', which the person opens.
bool seatVisible(Seat s) => s.isAgent && s.state != SeatState.stopped;

/// From this content width the Home is the page of the canvas (Needs you, Working now, Projects); narrower, the phone's cards.
const homeBodyMinWidth = 900.0;

/// The Rigs home: every enabled host at once (a host header, its usage and projects), each project's rigs as cards of
/// agent rows (needs you first), then the agents and shells running in that project outside a rig. The filter narrows to
/// the agents that need you or work; the host picker is a filter, All hosts by default. An unreachable host says so and
/// the others still load.
/// What a screen reader says for an agent's row on the home: its name and state, its context, and 'read only' when there is
/// no session to type into.
String seatRowLabel(Seat s) =>
    '${s.logicalId}, ${seatLabel(s)}${s.contextUsedPercent != null ? ', context ${s.contextUsedPercent!.round()} percent used' : ''}${s.sessionName == null ? ', read only' : ''}';

class RigsHome extends StatefulWidget {
  const RigsHome({super.key});
  @override
  State<RigsHome> createState() => _RigsHomeState();
}

class _RigsHomeState extends State<RigsHome> {
  Timer? _messages;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // The agents' last lines: read now and every 30s while the home is open (a feed reads at most every 45s).
    _messages = Timer.periodic(const Duration(seconds: 30), (_) => _loadMessages());
    // A held change of tier takes effect after 5 minutes without anything else changing: look again every 30s.
    _tick = Timer.periodic(const Duration(seconds: 30), (_) => mounted ? setState(() {}) : null);
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadMessages());
  }

  @override
  void dispose() {
    _messages?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  void _loadMessages() {
    if (!mounted) return;
    for (final h in AppScope.read(context).hosts) {
      fleet.feedFor(h).refreshMessages();
    }
  }

  /// One host's id, or null for All hosts.
  String? _host;

  /// The Mac Home's inline asks have nothing to show (reported by them): a needs-you count with no ask card to answer gets the strip.
  bool _noAsks = false;

  void _pickHost(BuildContext context, List<Host> hosts) => showActionRows(context, 'Show teams of', (
        items: [
          (_host == null ? Icons.check : Icons.dns_outlined, 'All computers', null, () => setState(() => _host = null)),
          for (final h in hosts) (_host == h.id ? Icons.check : Icons.dns_outlined, h.name, null, () => setState(() => _host = h.id)),
        ],
        danger: const [],
      ));

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final k = Tokens.of(context);
    // Live hosts first, offline ones after them (each group in the host list's order).
    final picked = [for (final h in store.hosts) if (_host == null || h.id == _host) h];
    fleet.sync(store.hosts);
    return AccountsWatch(child: Scaffold(
      body: ListenableBuilder(
        listenable: Listenable.merge([fleet, accountsNow, for (final h in picked) fleet.feedFor(h)]),
        builder: (context, _) {
          // Looked at on every change: a host going offline moves behind the live ones.
          final hosts = liveHostsFirst(picked);
          var needs = 0;
          for (final h in hosts) {
            // Not an offline host's: a failed poll keeps its last lists, which are not live (the Dashboard's rule).
            if (fleet.feedFor(h).error != null) continue;
            needs += hostActiveCounts(h).needs; // agents, action items and structured questions: the badge's and the Inbox's number
          }
          return LayoutBuilder(builder: (context, outer) {
          final wide = outer.maxWidth >= homeBodyMinWidth;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            // The phone's page header: the title, the host picker and the + on its line; nothing is pinned under it. The Mac's is the
            // page's own (title, summary, More).
            if (!wide) PageHeader(
              key: const ValueKey('rigs-bar'),
              title: 'Home',
              actions: [
                if (store.hosts.length > 1)
                  Tooltip(
                    message: 'Show teams of',
                    // The title is never cut: on the narrowest phones the picker is an icon (the sheet names the choice).
                    child: MediaQuery.sizeOf(context).width < 360
                        ? IconButton(
                            // 48 px tap area (the button's own); spoken and long-pressed as 'Computers: <the one shown>'.
                            tooltip: 'Computers: ${_host == null ? 'All computers' : store.hosts.firstWhere((h) => h.id == _host, orElse: () => store.hosts.first).name}',
                            icon: const Icon(Icons.dns_outlined),
                            onPressed: () => _pickHost(context, store.hosts))
                        : OutlinedButton(
                            style: compactAction,
                            child: Text('${_host == null ? 'All computers' : store.hosts.firstWhere((h) => h.id == _host, orElse: () => store.hosts.first).name} ▾'),
                            onPressed: () => _pickHost(context, store.hosts),
                          ),
                  ),
                IconButton(tooltip: 'New…', onPressed: () => showNew(context), icon: const Icon(Icons.add)),
              ],
            ),
            Expanded(
              child: LayoutBuilder(builder: (context, box) {
                final list = RefreshIndicator(
                  key: const ValueKey('rigs-cards'),
                  onRefresh: () => Future.wait([for (final h in hosts) fleet.feedFor(h).refresh(scan: true)]),
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                    children: [
                      if (needs > 0 && !wide) _needsStrip(k, needs),
                      if (!wide) ..._mainCards(context, hosts),
                      for (final h in hosts) ..._hostSection(context, h, many: store.hosts.length > 1, compact: !wide && box.maxWidth < 560),
                      if (_nothingListed(hosts)) _empty(context),
                    ],
                  ),
                );
                if (!wide) return PageColumn(child: list);
                return RefreshIndicator(
                  key: const ValueKey('rigs-cards'),
                  onRefresh: () => Future.wait([for (final h in hosts) fleet.feedFor(h).refresh(scan: true)]),
                  child: _homeBody(context, hosts, needs),
                );
              }),
            ),
          ]);
          });
        },
      ),
    ));
  }

  /// The Mac Home: what needs you, the agents working now, and the projects as cards.
  Widget _homeBody(BuildContext context, List<Host> hosts, int needs) {
    final k = Tokens.of(context);
    final work = <(DateTime?, WorkingRow)>[];
    final projects = <ProjectCard>[];
    for (final h in hosts) {
      final feed = fleet.feedFor(h);
      if (feed.error != null) continue;
      void open(Seat s, String rig) {
        useHost(context, h);
        detailNavigator(context).push(MaterialPageRoute(builder: (_) => seatScreen(rig, s)));
      }
      for (final p in feed.projects) {
        for (final r in _runningRigs(p)) {
          for (final s in r.seats) {
            if (!s.isAgent || s.held || seatStatusOf(s, feed) != Status.working) continue;
            work.add((s.lastActivityAt, WorkingRow(
              title: _said(h, s) ?? s.logicalId,
              sub: _said(h, s) == null ? h.rigLabel(r.rig.name) : '${s.logicalId} · ${h.rigLabel(r.rig.name)}',
              age: s.lastActivityAt == null ? null : ago(s.lastActivityAt),
              onTap: () => open(s, r.rig.name),
            )));
          }
        }
      }
      for (final p in _orderedProjects(h)) {
        final t = SeatTally(h, p.rigs, p.loose, project: p);
        final teams = _runningRigs(p).length;
        projects.add(ProjectCard(
          name: projectHeading(p).title,
          gone: p.nothingHere,
          needsYou: t.needs > 0,
          line: t.needs > 0
              ? [if (teams > 0) '$teams ${teams == 1 ? 'team' : 'teams'}', '${t.needs} ${t.needs == 1 ? 'needs' : 'need'} you'].join(' · ')
              : teams == 0
                  ? 'No team yet'
                  : ['$teams ${teams == 1 ? 'team' : 'teams'}', if (t.working > 0) '${t.working} working'].join(' · '),
          onTap: () {
            useHost(context, h);
            detailNavigator(context).push(MaterialPageRoute<void>(builder: (_) => ProjectScreen(path: p.path)));
          },
        ));
      }
    }
    // The newest work first.
    work.sort((a, b) => (b.$1 ?? DateTime(0)).compareTo(a.$1 ?? DateTime(0)));
    final summary = [
      if (needs > 0) '$needs need you',
      if (work.isNotEmpty) '${work.length} ${work.length == 1 ? 'agent is' : 'agents are'} working',
    ].join(' · ');
    final store = AppScope.of(context);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 24),
      children: [
        // The page's header: the title, what is going on, and More (New team, New…, which computers).
        Padding(
          padding: const EdgeInsets.only(bottom: 22),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Home', style: TextStyle(fontFamily: fontText, fontSize: 24, fontWeight: FontWeight.w600, height: 1.25, color: k.ink)),
                if (summary.isNotEmpty) Text(summary, style: TextStyle(fontSize: kText, color: k.muted)),
              ]),
            ),
            IconButton(
              tooltip: 'More',
              style: IconButton.styleFrom(minimumSize: const Size(44, 44), side: BorderSide(color: k.border), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
              onPressed: () => showActionRows(context, 'Home', (
                items: [
                  (Icons.add, 'New team…', null, () => showNew(context, kind: NewKind.rig)),
                  (Icons.add, 'New…', null, () => showNew(context)),
                  if (store.hosts.length > 1) (Icons.dns_outlined, 'Show teams of…', _host == null ? 'All computers' : store.hosts.firstWhere((h) => h.id == _host, orElse: () => store.hosts.first).name, () => _pickHost(context, store.hosts)),
                ],
                danger: const [],
              )),
              icon: Icon(Icons.more_horiz, color: k.muted),
            ),
          ]),
        ),
        // The asks, answerable in place (the first two; 'N more need you ›' goes to the Needs you page). The strip is for a count with no
        // ask to answer here.
        Padding(
          padding: EdgeInsets.only(bottom: needs > 0 && !_noAsks ? 12 : 0),
          child: RecentScreen(embedded: true, onEmpty: (e) => mounted && e != _noAsks ? setState(() => _noAsks = e) : null),
        ),
        if (needs > 0 && _noAsks) Padding(padding: const EdgeInsets.only(bottom: 12), child: _needsStrip(k, needs)),
        if (work.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 22),
            child: WorkingNowCard(
              rows: [for (final w in work) w.$2],
              onSeeAll: () => detailNavigator(context).push(MaterialPageRoute<void>(builder: (_) => const DashboardScreen())),
            ),
          ),
        if (projects.isNotEmpty) ProjectCards(cards: projects),
        if (_nothingListed(hosts)) _empty(context),
      ],
    );
  }

  /// One quick card per active team that has a main agent (the daemon's representative), in the order the teams are listed below.
  List<Widget> _mainCards(BuildContext context, List<Host> hosts) => [
        for (final h in hosts)
          if (fleet.feedFor(h).error == null)
            for (final p in fleet.feedFor(h).projects)
              for (final r in _runningRigs(p))
                if (rigTier(r) < 3)
                  for (final s in r.seats)
                    if (s.isMain)
                      MainAgentCard(
                        seat: s,
                        team: h.rigLabel(r.rig.name),
                        feed: fleet.feedFor(h),
                        onTap: () {
                          useHost(context, h);
                          detailNavigator(context).push(MaterialPageRoute(builder: (_) => seatScreen(r.rig.name, s)));
                        },
                      ),
      ];

  /// "2 agents need you · Answer ›": the way into the Inbox, where they are answered.
  Widget _needsStrip(Tokens k, int n) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Semantics(
          button: true,
          label: '$n need you, Answer',
          excludeSemantics: true,
          onTap: () => inboxRequests.value++,
          child: Material(
            color: k.waitFill,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(kRadius), side: BorderSide(color: k.waitLine)),
            child: InkWell(
              onTap: () => inboxRequests.value++,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(children: [
                  Icon(Icons.inbox_outlined, size: 18, color: k.wait),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Text('$n need you',
                          style: TextStyle(fontSize: kText, fontWeight: FontWeight.w700, color: k.ink))),
                  Text('Answer ›', style: TextStyle(fontSize: kText, fontWeight: FontWeight.w700, color: k.wait)),
                ]),
              ),
            ),
          ),
        ),
      );

  /// The rigs of [p] that are running (a stopped rig is on the sidebar and the project page, not here).
  List<RigWithSeats> _runningRigs(Project p) => [for (final r in p.rigs) if (r.rig.status != 'stopped') r];

  /// The agents of [p] outside a rig: all of them have a row, whatever they are doing (no clock folds one away).
  List<LooseAgent> _looseShown(Host host, Project p) => p.loose;

  /// A project's tier: its most urgent visible item. Null when it has none (only stopped rigs): it is not listed.
  int? _projectTier(Host host, Project p) {
    // A folder kept with nothing in it: listed last, greyed, with its x (it is not 'something running').
    if (p.nothingHere) return 4;
    final tiers = [
      for (final r in _runningRigs(p)) rigTier(r),
      for (final a in _looseShown(host, p)) looseTier(host, a),
      if (p.shells.isNotEmpty) 2,
    ];
    return tiers.isEmpty ? null : tiers.reduce((a, b) => a < b ? a : b);
  }

  bool _nothingListed(List<Host> hosts) =>
      hosts.isNotEmpty &&
      hosts.every((h) {
        final f = fleet.feedFor(h);
        return f.loaded && f.error == null && !f.projects.any((p) => _projectTier(h, p) != null && !p.nothingHere);
      });

  /// Nothing is running: a quiet note, with the ways to start something.
  Widget _empty(BuildContext context) {
    final k = Tokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 48),
      child: Column(children: [
        AppIcon(AppIconKind.rig, size: 36, color: k.faint),
        const SizedBox(height: 12),
        Text('Nothing is running', style: TextStyle(fontSize: kText, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text('Stopped teams and idle projects are under their computer in the sidebar.',
            textAlign: TextAlign.center, style: TextStyle(fontSize: kText, color: k.muted)),
        const SizedBox(height: 16),
        Wrap(spacing: 12, children: [
          FilledButton(onPressed: () => showNew(context, kind: NewKind.rig), child: const Text('New team')),
          OutlinedButton(onPressed: () => showNew(context), child: const Text('New agent')),
        ]),
      ]),
    );
  }

  /// The projects with something to show, the person's pins first in the order they pinned them, then by name; known projects, then
  /// other folders where something runs, the home folder last.
  List<Project> _orderedProjects(Host host) {
    final listed = [
      for (final p in fleet.feedFor(host).projects)
        if (_projectTier(host, p) != null) p
    ];
    // The person's pins in the order they pinned them, then by name; what is happening in a project shows on its row.
    final projects = stableOrder<Project>(listed,
        name: (p) => projectHeading(p).title,
        pinned: (p) {
          final i = host.pinnedFolders.indexOf(p.path);
          return i < 0 ? null : i;
        });
    // Known projects, then other folders where something runs, the home folder last; the order above is kept inside each.
    final ordered = [for (final g in [0, 1, 2]) ...projects.where((p) => projectGroup(p) == g)];
    return ordered;
  }

  List<Widget> _hostSection(BuildContext context, Host host, {required bool many, bool compact = false}) {
    final k = Tokens.of(context);
    final feed = fleet.feedFor(host);
    final hc = hostTextColor(host, k);
    final headed = many || (accountsNow.value[host.id]?.isNotEmpty ?? false);
    // A host folds only where it has a header to unfold it from.
    final folded = headed && fleet.hostFolded(host.id);
    final ordered = _orderedProjects(host);
    return [
      if (headed) ...[
        Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 4),
          // The host's settings (its editor), in the content panel.
          child: InkWell(
            onTap: () => detailNavigator(context).push(MaterialPageRoute<void>(builder: (_) => HostEditor(host: host))),
            // The host's list (Rescan, Restore all stopped rigs): the ⋯, or a long press.
            onLongPress: () => showHostActions(context, host),
            child: Row(children: [
              Container(width: 10, height: 10, color: hostColor(host, Tokens.of(context))),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(host.name,
                      style: metaText(context, color: hc).copyWith(fontWeight: FontWeight.w700))),
              // Folded: the active agents on the host (needs you in the accent); the usage stays. One fold state per host, the
              // sidebar's too (fleet.hostFolded).
              if (folded && feed.error == null) Padding(padding: const EdgeInsets.only(right: 8), child: HostActiveCount(host)),
              IconButton(
                tooltip: 'Actions for ${host.name}',
                splashRadius: 16,
                style: IconButton.styleFrom(minimumSize: const Size(32, 44), padding: EdgeInsets.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                onPressed: () => showHostActions(context, host),
                icon: Icon(Icons.more_horiz, size: 18, color: k.muted),
              ),
              IconButton(
                tooltip: folded ? 'Unfold ${host.name}' : 'Fold ${host.name}',
                splashRadius: 16, // the hover circle stays on the chevron, off the count
                // the chevron's button ends on the cards' right edge
                style: IconButton.styleFrom(minimumSize: const Size(32, 44), padding: EdgeInsets.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                onPressed: () => fleet.toggleHost(host.id),
                icon: FoldChevron(!folded),
              ),
            ]),
          ),
        ),
        // A wide window: the bars stay short rather than crossing the page.
        Align(alignment: Alignment.centerLeft, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 360), child: AccountLines(host))),
      ],
      // Always in the list, so the cards' Reveal below keeps its place (and its State) when the host folds or unfolds; the
      // row folds in and out with them.
      Reveal(
        open: feed.stale && feed.error == null && !folded,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text('Showing the last list · reading again', style: TextStyle(fontSize: kSmall, color: k.muted)),
        ),
      ),
      Reveal(
        open: feed.error != null && !folded,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            Expanded(
                child: Text('${host.name} is offline · ${host.address}:${host.daemonPort}',
                    style: TextStyle(fontSize: kText, color: k.muted))),
            TextButton(onPressed: feed.refresh, child: const Text('Retry')),
          ]),
        ),
      ),
      Reveal(open: !folded, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final p in ordered) ..._project(context, host, p),
      ])),
    ];
  }

  List<Widget> _project(BuildContext context, Host host, Project p) {
    final k = Tokens.of(context);
    final t = SeatTally(host, p.rigs, p.loose, project: p);
    final heading = projectHeading(p);
    final rigs = stableOrder<RigWithSeats>(_runningRigs(p), name: (r) => host.rigLabel(r.rig.name));
    final loose = stableOrder<LooseAgent>(_looseShown(host, p), name: (a) => a.name);
    void more() {
      useHost(context, host);
      showProjectActions(context, p.path);
    }

    return [
      Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 6),
        child: InkWell(
          onTap: () {
            useHost(context, host);
            detailNavigator(context).push(MaterialPageRoute<void>(builder: (_) => ProjectScreen(path: p.path)));
          },
          onLongPress: more,
          child: HoverBuilder(builder: (context, hovered) => Row(children: [
            // Orange when an agent needs you, green when some work, grey when it is empty or idle; a folder kept with nothing in it
            // is greyed all through (goneColor) until the x takes it out.
            ProjectTile(p.name, size: 22, gone: p.nothingHere),
            const SizedBox(width: 8),
            // One Expanded holds the title and its sub-line, so the x, the count and the ⋯ hug the right edge (a Flexible title
            // beside an Expanded sub-line shared the free space and left half of it empty).
            Expanded(
                child: Row(children: [
              Flexible(
                  child: Text(heading.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: kText, fontWeight: FontWeight.w700, color: p.nothingHere ? goneColor(k) : null))),
              const SizedBox(width: 8),
              Flexible(
                  child: Text(p.nothingHere ? 'nothing running · ${heading.sub}' : heading.sub,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: metaText(context, color: p.nothingHere ? goneColor(k) : k.muted))),
            ])),
            if (t.needs > 0) Text('${t.needs}', style: metaText(context, color: k.wait, weight: FontWeight.w700)),
            // The x: on a hover with a mouse, always for a finger (after a confirm).
            if (p.nothingHere)
              Opacity(
                  opacity: hovered || !navMouse() ? 1 : 0,
                  child: IgnorePointer(
                      ignoring: navMouse() && !hovered,
                      child: RemoveX(tooltip: 'Remove ${p.name} from the list', onPressed: () => removeFolder(context, host, p.path)))),
            IconButton(
                tooltip: 'Actions for ${p.name}',
                visualDensity: VisualDensity.compact,
                onPressed: more,
                icon: Icon(Icons.more_horiz, size: 18, color: k.muted)),
          ])),
        ),
      ),
      for (final r in rigs) _rigCard(context, host, p, r),
      if (loose.isNotEmpty || p.shells.isNotEmpty) _outsideRig(context, host, p, loose, const []),
    ];
  }

  Widget _rigCard(BuildContext context, Host host, Project p, RigWithSeats r) {
    final k = Tokens.of(context);
    // The card's tally, tint and icon come from its agents only: an ask in the queue is in the Inbox, and a header that says
    // 'needs you' over rows none of which does would contradict them.
    final counts = <Status, int>{};
    for (final s in r.seats) {
      if (s.isAgent && s.state != SeatState.stopped) counts[Status.of(s.state)] = (counts[Status.of(s.state)] ?? 0) + 1;
    }
    final needsYou = (counts[Status.needsYou] ?? 0) > 0;
    final key = Fleet.rigKey(host, r);
    // The agents of the card: the main agent, then by name; the stopped ones fold into '+N idle'.
    List<Seat> ordered(Iterable<Seat> seats) =>
        stableOrder<Seat>(seats, name: (s) => s.logicalId, main: (s) => s.isMain);
    // An agent with an ask open to you is never folded away with the stopped ones.
    final feed = fleet.feedFor(host);
    bool visible(Seat s) => seatVisible(s) || openAsksOf(feed, s).isNotEmpty;
    final seats = ordered([for (final s in r.seats) if (visible(s)) s]);
    final folded = ordered([for (final s in r.seats) if (s.isAgent && !visible(s)) s]);
    final open = homeIdleOpen.contains(key);
    final allIdle = rigTier(r) == 3;
    final label = host.rigLabel(r.rig.name);
    Widget rows(List<Seat> list, {bool dim = false}) => ListenableBuilder(
          listenable: minuteTick,
          builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final s in list)
              AgentRow(
                name: s.logicalId,
                mainMark: MainMarkOfSeat(s, pill: true),
                status: s.held ? Status.idle : seatStatusOf(s, feed),
                runtime: s.runtime,
                needsYou: !s.held && seatStatusOf(s, feed) == Status.needsYou,
                taskColor: s.launchFailed ? k.removed : null,
                // Only when it runs in another worktree than its rig.
                extra: dotJoin([seatPlaceChip(s, r.primaryCwd), seatAgentLine(s)]),
                task: s.launchFailed ? seatTask(s) : _said(host, s) ?? seatTask(s),
                age: s.lastActivityAt == null || s.launchFailed ? null : ago(s.lastActivityAt),
                context: s.launchFailed ? null : s.contextUsedPercent,
                dim: dim || s.held,
                openLabel: seatRowLabel(s),
                onTap: () {
                  useHost(context, host);
                  detailNavigator(context).push(MaterialPageRoute(builder: (_) => seatScreen(r.rig.name, s)));
                },
              ),
          ]),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      // A Container, not a DecoratedBox: it insets its child by the border, so the rows' own fills don't paint over it.
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: k.surface,
          border: Border.all(color: needsYou ? k.waitLine : k.border),
          borderRadius: BorderRadius.circular(kRadius),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // Only the header takes the needs-you tint: each row below keeps the plain ground, so its own state reads.
          Material(
            color: needsYou ? k.waitFill : Colors.transparent,
            borderRadius: BorderRadius.vertical(top: Radius.circular(kRadius)),
            child: InkWell(
              borderRadius: BorderRadius.circular(kRadius),
              onTap: () {
                useHost(context, host);
                detailNavigator(context).push(MaterialPageRoute<void>(builder: (_) => rigHome(r, p.name)));
              },
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                child: Row(children: [
                  // The team's grid icon and name take its state's colour (rigIconColor; with no host, its agents only, as the card's tally).
                  TeamGrid(r, size: 22, feed: fleet.feedFor(host)),
                  const SizedBox(width: 10),
                  // The name is what is scanned: it never gives way to the chip. On a narrow card the chip drops under it (same
                  // left edge); the name ellipsizes only when wider than the whole row.
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, box) => Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: box.maxWidth),
                            child: Text(label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: rigIconColor(k, r, null))),
                          ),
                          // Always on a rig card: the worktree it runs in.
                          if (r.primaryCwd != null) WorktreeChip(worktreeName(r.primaryCwd) ?? 'main'),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (allIdle) Text('all idle', style: metaText(context, color: k.muted)) else StatusTally(counts),
                ]),
              ),
            ),
          ),
          rows(seats),
          if (folded.isNotEmpty) ...[
            if (open) rows(folded, dim: true),
            _foldLine(context, key, folded.length, 'stopped', label),
          ],
        ]),
      ),
    );
  }

  /// What an agent last did or said, one line: its newest tool call ("EDIT lib/ui/kit.dart"), else its last reply's first
  /// line, from the chat logs the Inbox already reads. Null without a cached log (the row then says its state).
  String? _said(Host host, Seat s) {
    // An agent on a shell says what it waits on (the nested row below it), in the muted text.
    if (s.state == SeatState.shell) {
      final job = s.jobs.where((j) => j.isShell).firstOrNull;
      if (job != null) return 'waiting on ${job.short}';
      if (s.waitingSubagents > 0) return 'waiting on ${s.waitingSubagents == 1 ? 'a subagent' : '${s.waitingSubagents} subagents'}';
    }
    final m = fleet.feedFor(host).lastMessages[chatKey(s)];
    if (m == null) return null;
    if (m.tool != null && m.tool!.isNotEmpty) return m.tool;
    if (m.fromUser) return null;
    final line = m.text.split('\n').map((l) => l.trim()).firstWhere((l) => l.isNotEmpty, orElse: () => '');
    return line.isEmpty ? null : line;
  }

  void _openShells(BuildContext context, Host host, LooseAgent a, String project, AgentJob? tapped) {
    useHost(context, host);
    detailNavigator(context).push(MaterialPageRoute<void>(builder: (_) => ShellsScreen(host: host, seat: a.toSeat(), title: a.name, project: project, tapped: tapped)));
  }

  /// The agents running in the project outside a rig, with their subagents and shells nested, then the project's shells.
  Widget _outsideRig(BuildContext context, Host host, Project p, List<LooseAgent> loose, List<LooseAgent> folded) {
    final k = Tokens.of(context);
    final foldKey = 'a:${host.id}|${p.path}';
    final open = homeIdleOpen.contains(foldKey);
    Widget row(Status status, StatusKind kind, String title, String meta, {double indent = 0, String? age, VoidCallback? onTap, String? branch, String? runtime, bool noIcon = false}) =>
        AgentRow(name: title, status: status, kind: kind, runtime: runtime, extra: branch, task: meta.toLowerCase() == status.label.toLowerCase() ? null : meta, age: age, indent: indent, noIcon: noIcon, onTap: onTap);
    // The idle agents (older than 10 minutes), dimmed, when the fold is open.
    List<Widget> idleRows() => [
          for (final a in folded)
            Opacity(
              opacity: 0.6,
              child: row(Status.of(looseState(host, a)), StatusKind.agent, a.name, looseStatus(a, null, jobsOfLoose(host, a), subagentsWaitingOf(host, a), looseGone(host, a)),
                  age: a.lastActivityAt == null ? null : ago(a.lastActivityAt), runtime: a.runtime, branch: worktreeName(a.cwd), onTap: () {
                useHost(context, host);
                openLooseAgent(detailNavigator(context), a, p.rigs);
              }),
            ),
        ];
    // At most three shells under an agent, then '+N more'; each opens the agent's shells (live output and a Stop).
    List<Widget> shellRows(LooseAgent a) {
      final (:shown, :more) = capShells(jobsOfLoose(host, a));
      return [
        for (final j in shown)
          row(Status.shell, StatusKind.shell, j.short, j.isMonitor ? 'monitor' : 'shell', indent: 32, age: ago(homeNow().subtract(j.elapsed)),
              onTap: () => _openShells(context, host, a, p.name, j)),
        if (more > 0) row(Status.shell, StatusKind.shell, '+$more more', '', indent: 32, noIcon: true, onTap: () => _openShells(context, host, a, p.name, null)),
      ];
    }

    final rows = <Widget>[
      for (final a in loose) ...[
        row(Status.of(looseState(host, a)), StatusKind.agent, a.name,
            looseStatus(a, null, jobsOfLoose(host, a), subagentsWaitingOf(host, a), looseGone(host, a)),
            age: a.lastActivityAt == null ? null : ago(a.lastActivityAt),
            // Outside a rig the project's main checkout is the default: only another worktree is named.
            runtime: a.runtime, branch: worktreeName(a.cwd), onTap: () {
          useHost(context, host);
          openLooseAgent(detailNavigator(context), a, p.rigs);
        }),
        for (final sub in fleet.feedFor(host).subagentsOf(a.toSeat()))
          row(Status.working, StatusKind.subagent, sub.title, 'subagent',
              indent: 32, age: (sub.lastWrite ?? sub.started) == null ? null : ago(sub.lastWrite ?? sub.started)),
        ...shellRows(a),
      ],
      for (final sh in p.shells)
          row(Status.idle, StatusKind.shell, host.shellLabel(sh.name), 'shell in this project', onTap: () {
            useHost(context, host);
            openShell(context, sh);
          }),
      if (open) ...idleRows(),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: k.surface, border: Border.all(color: k.border), borderRadius: BorderRadius.circular(kRadius)),
        child: Column(children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) Divider(height: 1, color: k.border),
            rows[i],
          ],
          if (folded.isNotEmpty) _foldLine(context, foldKey, folded.length, folded.length == 1 ? 'idle agent' : 'idle agents', p.name, divider: rows.isNotEmpty),
        ]),
      ),
    );
  }

  /// The '+N idle  show ▾' line at the foot of a card: the same for a rig's agents and a project's loose agents. The whole
  /// line taps; open it reads 'fewer ▴', and the state is remembered for the session under [key].
  Widget _foldLine(BuildContext context, String key, int count, String noun, String of, {bool divider = true}) {
    final k = Tokens.of(context);
    final open = homeIdleOpen.contains(key);
    void toggle() => setState(() => open ? homeIdleOpen.remove(key) : homeIdleOpen.add(key));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (divider) Divider(height: 1, color: k.border),
      Semantics(
        button: true,
        expanded: open,
        label: open ? 'Show fewer $noun of $of' : 'Show $count $noun of $of',
        excludeSemantics: true,
        onTap: toggle,
        child: InkWell(
          onTap: toggle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(children: [
              Text(open ? '$count $noun' : '+$count $noun', style: metaText(context, color: k.muted)),
              const Spacer(),
              Text(open ? 'fewer ▴' : 'show ▾', style: metaText(context, color: k.muted)),
            ]),
          ),
        ),
      ),
    ]);
  }
}
