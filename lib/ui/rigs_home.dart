import 'recent_screen.dart' show RecentScreen;
import 'dashboard_screen.dart' show DashboardScreen;
import 'home_body.dart';
import 'team_grid.dart';
import 'main_agent_card.dart';
import 'dart:async';

import '../data/projects.dart' show projectGroup;
import 'package:flutter/material.dart';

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
import 'kit.dart';
import 'loose_agent_screen.dart';
import 'new_sheet.dart' show NewKind, showNew;
import 'needs_you_banner.dart' show inboxRequests;
import 'page_column.dart';
import 'project_actions.dart' show openShell, showProjectActions;
import 'project_screen.dart' show ProjectScreen;
import 'project_tally.dart';
import 'chat_screen.dart' show seatScreen;
import 'status_shape.dart';
import 'action_rows.dart' show showActionRows;
import 'theme.dart';
import 'tiles_screen.dart' show rigHome;
import 'questions_tab.dart' show seatStatusOf;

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
          return LayoutBuilder(builder: (context, box) {
            // The Mac's page (canvas: summary, asks, Working now, Projects) from this width; narrower and on the phone, the phone's.
            final wide = box.maxWidth >= homeBodyMinWidth;
            return RefreshIndicator(
              key: const ValueKey('rigs-cards'),
              onRefresh: () => Future.wait([for (final h in hosts) fleet.feedFor(h).refresh(scan: true)]),
              child: wide ? _homeBody(context, hosts, needs) : PageColumn(maxWidth: 720, alignment: Alignment.topLeft, child: _phoneBody(context, hosts, needs)),
            );
          });
        },
      ),
    ));
  }

  /// The page's top: 'Home' (24 px), [summary] under it on the Mac, and its buttons.
  Widget _homeHeader(BuildContext context, {String summary = '', required List<Widget> actions}) {
    final k = Tokens.of(context);
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Home', key: const ValueKey('rigs-bar'), style: TextStyle(fontFamily: fontText, fontSize: 24, fontWeight: FontWeight.w600, height: 1.25, color: k.ink)))),
          if (summary.isNotEmpty) Text(summary, style: TextStyle(fontSize: kText, color: k.muted)),
        ]),
      ),
      ...actions,
    ]);
  }

  /// The phone's Home: the asks (the first, answerable in place), each team's main agent, then a card per project with its teams,
  /// agents outside a team and shells as 48 px rows.
  Widget _phoneBody(BuildContext context, List<Host> hosts, int needs) {
    final k = Tokens.of(context);
    final store = AppScope.of(context);
    final cards = <Widget>[];
    for (final h in hosts) {
      final feed = fleet.feedFor(h);
      if (feed.error != null) continue;
      for (final p in _orderedProjects(h)) {
        cards.add(_projectCard(context, h, p));
      }
    }
    final offline = [for (final h in hosts) if (fleet.feedFor(h).error != null) h];
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        _homeHeader(context, actions: [
          if (store.hosts.length > 1)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: IconButton(
                // Which computers' teams are shown (the 'Show teams of' list).
                tooltip: 'Computers: ${_host == null ? 'All computers' : store.hosts.firstWhere((h) => h.id == _host, orElse: () => store.hosts.first).name}',
                style: IconButton.styleFrom(minimumSize: const Size(44, 44), side: BorderSide(color: k.border), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                onPressed: () => _pickHost(context, store.hosts),
                icon: Icon(Icons.dns_outlined, color: k.muted),
              ),
            ),
          IconButton(
            // The accent +: the New sheet (agent, shell or team), as the phone's + always was.
            tooltip: 'New…',
            style: IconButton.styleFrom(backgroundColor: k.accent, foregroundColor: k.onAccent, minimumSize: const Size(44, 44), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
            onPressed: () => showNew(context),
            icon: const Icon(Icons.add, size: 20),
          ),
        ]),
        const SizedBox(height: 12),
        // The asks: the first one answerable in place; 'N more need you ›' goes to the Needs you tab. The strip is for a count with no
        // ask to answer here.
        RecentScreen(embedded: true, embeddedMax: 1, onEmpty: (e) => mounted && e != _noAsks ? setState(() => _noAsks = e) : null),
        if (needs > 0 && _noAsks) Padding(padding: const EdgeInsets.only(bottom: 12), child: _needsStrip(k, needs)),
        ..._mainCards(context, hosts),
        for (final h in offline)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(children: [
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(text: '${h.name} is offline', style: TextStyle(color: Status.failed.color(k), fontWeight: FontWeight.w600)),
                    TextSpan(text: ' · ${h.address}:${h.daemonPort}', style: TextStyle(color: k.muted)),
                  ]),
                  style: TextStyle(fontSize: kText),
                ),
              ),
              TextButton(onPressed: fleet.feedFor(h).refresh, child: const Text('Retry')),
            ]),
          ),
        for (final c in cards) Padding(padding: const EdgeInsets.only(bottom: 12), child: c),
        if (_nothingListed(hosts)) _empty(context),
      ],
    );
  }

  /// A project's card: its teams, then its agents outside a team, then its shells.
  Widget _projectCard(BuildContext context, Host host, Project p) {
    final k = Tokens.of(context);
    final heading = projectHeading(p);
    final rigs = stableOrder<RigWithSeats>(_runningRigs(p), name: (r) => host.rigLabel(r.rig.name));
    final loose = stableOrder<LooseAgent>(_looseShown(host, p), name: (a) => a.name);
    final rows = <HomeRow>[];
    for (final r in rigs) {
      final t = SeatTally(host, [r], const []);
      final status = t.needs > 0 ? Status.needsYou : t.failed > 0 ? Status.failed : t.working > 0 || t.shell > 0 ? Status.working : Status.idle;
      rows.add(HomeRow(
        leading: TeamGrid(r, size: 20, feed: fleet.feedFor(host)),
        name: host.rigLabel(r.rig.name),
        color: rigIconColor(k, r, null),
        status: status,
        onTap: () {
          useHost(context, host);
          detailNavigator(context).push(MaterialPageRoute<void>(builder: (_) => rigHome(r, p.name)));
        },
      ));
    }
    for (final a in loose) {
      final status = Status.of(looseState(host, a));
      rows.add(HomeRow(
        leading: RuntimeGlyph(a.runtime, size: 20, color: statusInk(status, k)),
        name: a.name,
        color: statusInk(status, k),
        status: status,
        onTap: () {
          useHost(context, host);
          openLooseAgent(detailNavigator(context), a, p.rigs);
        },
      ));
    }
    for (final sh in p.shells) {
      final status = sh.running ? Status.working : Status.idle;
      rows.add(HomeRow(
        leading: AppIcon(shellGlyph(sh.command), size: 20, color: sh.running ? k.shell : k.muted),
        name: host.shellLabel(sh.name),
        color: sh.running ? k.shell : k.muted,
        status: status,
        statusColor: sh.running ? k.shell : null,
        onTap: () {
          useHost(context, host);
          openShell(context, sh);
        },
      ));
    }
    return PhoneProjectCard(
      name: heading.title,
      gone: p.nothingHere,
      rows: [for (var i = 0; i < rows.length; i++) i == rows.length - 1 ? rows[i].asLast() : rows[i]],
      onTap: () {
        useHost(context, host);
        detailNavigator(context).push(MaterialPageRoute<void>(builder: (_) => ProjectScreen(path: p.path)));
      },
      onMore: () {
        useHost(context, host);
        showProjectActions(context, p.path);
      },
    );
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
          child: _homeHeader(context, summary: summary, actions: [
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
}
