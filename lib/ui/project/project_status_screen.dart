import 'package:flutter/material.dart';

import '../../data/fleet.dart';
import '../../data/host_store.dart' show isDesktop;
import '../../main.dart';
import '../../models.dart';
import '../common.dart';
import '../desktop_shell.dart' show detailNavigator, leaveRemovedProject;
import '../kit.dart';
import '../project_actions.dart' show projectNameOf;
import '../project_screen.dart';
import '../rig/queue_board.dart' show showQueueCard;
import '../rig/work_queue_screen.dart' show isOpenQueueState, openSeatOf;
import '../rig/queue_actions.dart' show markItemDone, reassignItem;
import '../status_shape.dart';
import '../thinking_dots.dart';
import '../theme.dart';
import 'project_status.dart';

/// A project's status: the work rows of all its teams, grouped by what the person has to do (Waiting for you, In progress, Blocked,
/// Done today). The count cards and the team chips filter; a row opens its task. The project's teams and worktrees are one tap away.
class ProjectStatusScreen extends StatefulWidget {
  const ProjectStatusScreen({super.key, required this.path});
  final String path;

  @override
  State<ProjectStatusScreen> createState() => _ProjectStatusScreenState();
}

class _ProjectStatusScreenState extends State<ProjectStatusScreen> with Polling {
  /// Team name → its rows, as last read; a team that could not be read keeps what it had and is in [_failed].
  final Map<String, List<QueueItem>> _byTeam = {};
  final Set<String> _failed = {};
  bool _loaded = false;
  String? _team;
  StatusGroup? _group;
  final Set<StatusGroup> _expanded = {};
  HostFeed? _feed;
  Set<String>? _yours;

  static const _doneShown = 2, _openShown = 5;

  Project? get _project {
    final host = AppScope.read(context).active;
    return host == null ? null : fleet.feedFor(host).projects.where((p) => p.path == widget.path).firstOrNull;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final host = AppScope.read(context).active;
    final feed = host == null ? null : fleet.feedFor(host);
    if (!identical(feed, _feed)) {
      _feed?.removeListener(_onFeed);
      _feed = feed?..addListener(_onFeed);
      _yours = _yoursOf();
    }
  }

  @override
  void dispose() {
    _feed?.removeListener(_onFeed);
    super.dispose();
  }

  /// The asks the person can answer: the ids in the host's Needs you feed; null while not known.
  Set<String>? _yoursOf() {
    final feed = _feed;
    if (feed == null || !feed.loaded || feed.attentionFailed) return null;
    return {
      for (final i in feed.needsYouItems)
        if (i.action?.requestId case final id?) id
    };
  }

  void _onFeed() {
    if (!mounted) return;
    setState(() => _yours = _yoursOf());
    if (!_loaded) load(); // the project's teams were not known when the page opened
    // Removed from the list (from its Teams and worktrees page): this page goes too, back one screen or, as the panel's root, home.
    if (_loaded && _project == null && _feed?.loaded == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final nav = Navigator.of(context);
        final route = ModalRoute.of(context);
        nav.popUntil((r) => r == route);
        if (!leaveRemovedProject(context, widget.path) && nav.canPop()) nav.pop();
      });
    }
  }

  @override
  Future<void> load() async {
    final api = AppScope.clientOf(context);
    final project = _project;
    if (api == null || project == null) return;
    final rigs = [for (final r in project.rigs) r.rig];
    final read = <String, List<QueueItem>>{};
    final failed = <String>{};
    // Three teams at a time: one read each, no project-wide endpoint.
    for (var i = 0; i < rigs.length; i += 3) {
      await Future.wait([
        for (final r in rigs.skip(i).take(3))
          api.queueBoard(r.name).then((rows) => read[r.name] = rows).catchError((Object _) {
            failed.add(r.name);
            return const <QueueItem>[];
          })
      ]);
    }
    if (!current(api)) return;
    setState(() {
      _byTeam
        ..removeWhere((k, _) => !read.containsKey(k) && !failed.contains(k))
        ..addAll(read);
      _failed
        ..clear()
        ..addAll(failed);
      _loaded = true;
    });
  }

  Map<String, QueueItem> get _byId => {
        for (final rows in _byTeam.values)
          for (final q in rows) q.id: q
      };

  Rig? _rigNamed(String team) => _project?.rigs.where((r) => r.rig.name == team).firstOrNull?.rig;

  void _answer(StatusRow r) {
    final rig = _rigNamed(r.team);
    final open = rig == null ? null : openSeatOf(context, rig, r.q.sourceSession, questions: r.q.id);
    if (open == null) return toast(context, 'The agent that asked isn\'t in ${r.team} any more.', kind: ToastKind.info);
    open.open();
  }

  void _open(StatusRow r) {
    if (r.group == StatusGroup.waiting) return _answer(r);
    final rig = _rigNamed(r.team);
    final rows = ValueNotifier<List<QueueItem>>(_byTeam[r.team] ?? const []);
    showQueueCard(context,
        id: r.q.id,
        live: rows,
        yours: _yours,
        onAnswer: (q) => _answer(StatusRow(r.team, q, StatusGroup.waiting)),
        actions: (q) => Row(children: [
              if (rig != null && isOpenQueueState(q.state)) ...[
                OutlinedButton(onPressed: () => reassignItem(context, rig, q, onDone: load), style: compactAction, child: const Text('Reassign…')),
                const SizedBox(width: 8),
                OutlinedButton(onPressed: () => markItemDone(context, q, onDone: load), style: compactAction, child: const Text('Mark done…')),
              ],
            ]));
  }

  void _teams() => detailNavigator(context).push(MaterialPageRoute<void>(builder: (_) => ProjectScreen(path: widget.path)));

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final project = _project;
    final teams = [for (final r in project?.rigs ?? <RigWithSeats>[]) r.rig.name];
    final now = appNow();
    final inTeam = {
      for (final e in _byTeam.entries)
        if (_team == null || e.key == _team) e.key: e.value
    };
    final all = statusRows(inTeam, now, _yours);
    final shown = [for (final r in all) if (_group == null || r.group == _group) r];
    final byId = _byId;
    final partial = _failed.isNotEmpty && (_team == null || _failed.contains(_team));
    String count(StatusGroup g) => '${all.where((r) => r.group == g).length}${partial ? '+' : ''}';

    final teamsLink = TextButton(
      onPressed: _teams,
      style: TextButton.styleFrom(foregroundColor: k.accent, minimumSize: const Size(44, 44), alignment: Alignment.centerLeft)
          .merge(compactAction),
      child: const Text('Teams and worktrees ›', style: TextStyle(fontWeight: FontWeight.w600)),
    );
    final cards = [
      for (final g in StatusGroup.values)
        _CountCard(
          label: g.label,
          count: count(g),
          amber: g == StatusGroup.waiting,
          selected: _group == g,
          onTap: () => setState(() => _group = _group == g ? null : g),
        )
    ];
    return Scaffold(
      body: Column(children: [
        PageHeader(
          title: '${project == null ? projectNameOf(widget.path) : projectNameOf(project.path)} status',
          subtitle: isDesktop && teams.isNotEmpty
              ? Text('Work and tickets from all ${teams.length} ${teams.length == 1 ? 'team' : 'teams'}', style: TextStyle(color: k.muted, fontSize: kSmall))
              : null,
          actions: [if (isDesktop) teamsLink],
        ),
        Expanded(
          child: !_loaded
              ? const Center(child: ThinkingDots())
              : ListView(padding: EdgeInsets.fromLTRB(isDesktop ? 20 : 12, 16, isDesktop ? 20 : 12, 28), children: [
                  if (!isDesktop) Align(alignment: Alignment.centerLeft, child: teamsLink),
                  if (_failed.isNotEmpty)
                    _Banner('Could not reach ${AppScope.read(context).active?.name ?? 'the computer'}. Showing what we last had.', onRetry: load),
                  if (all.isEmpty && _team == null && _group == null && _failed.isEmpty) ...[
                    const _Empty('Nothing here yet', 'Work and tickets from your teams show up here.'),
                  ] else ...[
                    isDesktop
                        ? Row(children: [for (var i = 0; i < cards.length; i++) ...[if (i > 0) const SizedBox(width: 12), Expanded(child: cards[i])]])
                        : LayoutBuilder(
                            builder: (context, box) => Wrap(spacing: 12, runSpacing: 12, children: [
                              for (final c in cards) SizedBox(width: (box.maxWidth - 12) / 2, child: c)
                            ]),
                          ),
                    const SizedBox(height: 16),
                    if (teams.length > 1) ...[
                      _chips(teams),
                      const SizedBox(height: 12),
                    ],
                    if (shown.isEmpty)
                      _NoRows(
                        text: 'Nothing in ${_group?.label ?? 'status'}${_team == null ? '' : ' for $_team'}.',
                        onAll: () => setState(() {
                          _group = null;
                          _team = null;
                        }),
                      ),
                    for (final g in StatusGroup.values)
                      if (shown.where((r) => r.group == g).toList() case final rows when rows.isNotEmpty)
                        _GroupCard(
                          group: g,
                          count: count(g),
                          rows: rows,
                          limit: g == StatusGroup.done ? _doneShown : _openShown,
                          expanded: _expanded.contains(g),
                          onMore: () => setState(() => _expanded.add(g)),
                          byId: byId,
                          now: now,
                          onOpen: _open,
                          onAnswer: _answer,
                        ),
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('Each group keeps its order, oldest first, so rows do not jump. Tap a number to show only that group. Tap a row to open the task.',
                          style: metaText(context, color: k.muted)),
                    ),
                  ],
                ]),
        ),
      ]),
    );
  }

  Widget _chips(List<String> teams) {
    final pills = FilterPills<String>(
      values: ['', ...teams],
      labels: ['All teams', ...teams],
      selected: _team ?? '',
      onChanged: (t) => setState(() => _team = t.isEmpty ? null : t),
      semanticLabel: 'Team',
    );
    // One line that scrolls sideways on a phone; wraps on the Mac.
    return isDesktop ? pills : SingleChildScrollView(scrollDirection: Axis.horizontal, child: pills);
  }
}

class _CountCard extends StatelessWidget {
  const _CountCard({required this.label, required this.count, required this.amber, required this.selected, required this.onTap});
  final String label, count;
  final bool amber, selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: '$label, $count',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: selected ? k.selected : k.surface,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14), side: BorderSide(color: selected ? k.accent : k.border, width: selected ? 2 : 1)),
        child: InkWell(
          customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(count, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: amber ? k.wait : k.ink, height: 1.1)),
                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kSmall, color: k.muted)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({
    required this.group,
    required this.count,
    required this.rows,
    required this.limit,
    required this.expanded,
    required this.onMore,
    required this.byId,
    required this.now,
    required this.onOpen,
    required this.onAnswer,
  });
  final StatusGroup group;
  final String count;
  final List<StatusRow> rows;
  final int limit;
  final bool expanded;
  final VoidCallback onMore;
  final Map<String, QueueItem> byId;
  final DateTime now;
  final void Function(StatusRow) onOpen, onAnswer;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final amber = group == StatusGroup.waiting;
    final visible = expanded ? rows : rows.take(limit).toList();
    final rest = rows.length - visible.length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Container(
        decoration: BoxDecoration(
          color: amber ? k.waitFill : k.surface,
          border: Border.all(color: amber ? k.waitLine : k.border),
          borderRadius: BorderRadius.circular(14),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: EdgeInsets.fromLTRB(isDesktop ? 20 : 12, 12, isDesktop ? 20 : 12, 8),
            child: Row(children: [
              Expanded(child: Text(group.label, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: amber ? k.wait : k.ink))),
              Text(count, style: TextStyle(fontSize: kSmall, color: amber ? k.wait : k.muted)),
            ]),
          ),
          for (final r in visible)
            _Row(row: r, words: rowWords(r, byId), age: statusAge(r.q, now), onOpen: () => onOpen(r), onAnswer: () => onAnswer(r)),
          if (rest > 0)
            InkWell(
              onTap: onMore,
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                alignment: Alignment.centerLeft,
                padding: EdgeInsets.symmetric(horizontal: isDesktop ? 20 : 12),
                decoration: BoxDecoration(border: Border(top: BorderSide(color: amber ? k.waitLine : k.divider))),
                child: Text('Show $rest more', style: TextStyle(fontSize: kText, color: k.accent)),
              ),
            ),
        ]),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.row, required this.words, required this.age, required this.onOpen, required this.onAnswer});
  final StatusRow row;
  final String words, age;
  final VoidCallback onOpen, onAnswer;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final g = row.group;
    final amber = g == StatusGroup.waiting;
    final failed = row.q.state == 'failed';
    final icon = switch (g) {
      StatusGroup.waiting => const StatusShape(Status.needsYou, size: 16),
      StatusGroup.progress => const StatusShape(Status.working, size: 16),
      StatusGroup.blocked => const StatusShape(Status.failed, size: 16),
      StatusGroup.done => failed
          ? const StatusShape(Status.failed, size: 16)
          : Icon(Icons.check, size: 16, color: k.muted, semanticLabel: 'Done'),
    };
    final wordColor = amber ? k.wait : (g == StatusGroup.blocked || failed ? k.removed : k.muted);
    final button = isDesktop && amber
        ? FilledButton(
            onPressed: onAnswer,
            style: compactAction,
            // A command ask has no questions: Allow; a question: Answer.
            child: Text(row.q.humanQuestions.isEmpty ? 'Allow' : 'Answer'),
          )
        : null;
    return InkWell(
      onTap: onOpen,
      child: Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: EdgeInsets.symmetric(horizontal: isDesktop ? 20 : 12, vertical: 8),
        decoration: BoxDecoration(border: Border(top: BorderSide(color: amber ? k.waitLine : k.divider))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          icon,
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(row.q.summary,
                  maxLines: isDesktop ? 3 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: kText, fontWeight: FontWeight.w500, color: g == StatusGroup.done ? k.muted : k.ink)),
              const SizedBox(height: 4),
              Wrap(spacing: 8, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
                  decoration: BoxDecoration(border: Border.all(color: k.border), borderRadius: BorderRadius.circular(999)),
                  child: Text(row.team, style: TextStyle(fontSize: kSmall - 1, color: k.ink)),
                ),
                Text(words, style: TextStyle(fontSize: kSmall, color: wordColor)),
              ]),
            ]),
          ),
          const SizedBox(width: 8),
          Text(age, style: TextStyle(fontSize: kSmall, color: amber ? k.wait : k.muted)),
          if (button != null) ...[const SizedBox(width: 12), button],
        ]),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner(this.text, {required this.onRetry});
  final String text;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      decoration: BoxDecoration(border: Border.all(color: k.removed), borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        Expanded(child: Text(text, style: TextStyle(fontSize: kText, color: k.ink))),
        TextButton(onPressed: onRetry, child: const Text('Try again')),
      ]),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty(this.title, this.line);
  final String title, line;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: k.surface, border: Border.all(color: k.border), borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: k.ink)),
        const SizedBox(height: 4),
        Text(line, style: TextStyle(fontSize: kSmall, color: k.muted)),
      ]),
    );
  }
}

class _NoRows extends StatelessWidget {
  const _NoRows({required this.text, required this.onAll});
  final String text;
  final VoidCallback onAll;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(children: [
        Flexible(child: Text(text, style: TextStyle(fontSize: kText, color: k.muted))),
        TextButton(onPressed: onAll, child: const Text('Show all')),
      ]),
    );
  }
}
