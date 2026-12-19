import 'dart:async';

import 'package:flutter/material.dart';

import 'animated_cards.dart';
import 'empty_note.dart';
import '../data/host_store.dart' show isDesktop;
import '../data/chat_cache.dart';
import '../data/core_answer.dart';
import '../data/core_app.dart';
import '../data/core_ask.dart';
import '../data/fleet.dart';
import '../data/needs_you.dart' show askMoved, askSig, askerRig, attentionTarget;
import '../data/usage_rings.dart';
import '../main.dart';
import '../models.dart';
import '../terminal/transport.dart';
import 'chat_screen.dart';
import 'common.dart';
import 'desktop_shell.dart';
import 'inbox/answering.dart';
import 'inbox/core_ask_card.dart';
import 'inbox/needs_you_card.dart';
import 'inbox/person_reply.dart';
import 'permission_card.dart' show OpenAgent, RequestCard;
import 'kit.dart';
import 'page_column.dart';
import 'loose_agent_screen.dart';
import 'needs_you_banner.dart' show inboxRequests;
import 'rig/queue_board.dart' show boardColors, boardMark, forYou, rowStatus;
import 'rig/rig_chat.dart';
import 'rig/work_queue_screen.dart' show isOpenQueueState;
import '../api/openrig_client.dart' show OpenRigClient;
import 'status_shape.dart';
import 'theme.dart';
import 'terminal_screen.dart';
import 'agent_panels.dart' show hasQuestions;
import 'agent_panels_sheet.dart' show questionsOnOpen;

/// The Inbox: what's waiting on you on every host, answerable right on its card, then the newest handoffs seats
/// sent each other. Working agents are in the sidebar.
class RecentScreen extends StatefulWidget {
  const RecentScreen({super.key, this.visible = true, this.embedded = false, this.embeddedMax = 2, this.onEmpty});

  /// Told when the screen starts or stops being empty (it shows only 'Nothing needs you': no card, problem, handoff or note).
  final ValueChanged<bool>? onEmpty;

  /// Only the ask cards (the first [embeddedMax], then 'N more need you ›'), answerable in place, for the Mac Home: no page, no
  /// header, no task changes. [onEmpty] is then told whether there is no ask to show.
  final bool embedded;
  final int embeddedMax;

  /// On screen: only then are the agents' logs read over SSH.
  final bool visible;

  @override
  State<RecentScreen> createState() => _RecentScreenState();
}

class _RecentScreenState extends State<RecentScreen> {
  List<HostFeed> _feeds = const [];
  Listenable _merged = toastProblems;
  Timer? _messages;
  bool? _reportedEmpty;

  /// The newest queue rows on each host (read 100 by creation, so a task that finished comes back by its change), by host id.
  final Map<String, List<QueueItem>> _handoffs = {};

  /// Each host's structured questions (the Core app job) and its state, by host id.
  final Map<String, (CoreApp, List<CoreAsk>)> _core = {};

  /// Questions answered here: kept on screen as 'Answered' after the host stops listing them, by `hostId|requestId`.
  final Map<String, CoreAsk> _tracked = {};

  /// The order questions first appeared in: a question keeps its place after it is answered and leaves the host's list.
  final List<String> _askOrder = [];

  /// Each waiting agent's ask from its log, and what it was loaded for.
  final Map<String, PendingAsk?> _pending = {};
  final Map<String, String> _pendingFor = {};

  /// Answered from here: hidden until the feed catches up.
  final Map<String, (DateTime, String)> _answered = {};

  @override
  void initState() {
    super.initState();
    _messages = Timer.periodic(const Duration(seconds: 30), (_) => _loadMessages());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadMessages();
      if (mounted && usageNow.stale) usageNow.fetch(AppScope.read(context).hosts).catchError((_) {});
    });
  }

  @override
  void didUpdateWidget(RecentScreen old) {
    super.didUpdateWidget(old);
    if (widget.visible && !old.visible) _loadMessages();
  }

  @override
  void dispose() {
    _messages?.cancel();
    super.dispose();
  }

  void _syncFeeds(List<Host> hosts) {
    final feeds = fleet.sync(hosts);
    if (feeds.length == _feeds.length &&
        [for (var i = 0; i < feeds.length; i++) identical(feeds[i], _feeds[i])].every((x) => x)) {
      return;
    }
    _feeds = feeds;
    _merged = Listenable.merge([...feeds, toastProblems]);
  }

  void _loadMessages({bool force = false}) {
    if (!mounted || !widget.visible) return;
    for (final f in _feeds) {
      if (f.loaded) f.refreshMessages(force: force);
    }
    _loadHandoffs();
    _loadCore();
    for (final f in _feeds) {
      if (f.loaded) f.refreshPrs([for (final (s, r) in f.chatAgents) if (s.cwd ?? r?.primaryCwd case final d?) d]);
    }
  }

  /// The feed's asks each host's last Core read was for, by host id: the feed listing others reads again (to read new
  /// ones by id, and to count each ask once).
  final Map<String, String> _coreFor = {};

  Future<void> _loadCore() => Future.wait([
        for (final f in _feeds)
          loadCoreAsks(AppScope.read(context), f.host, requests: (() {
            _coreFor[f.host.id] = _feedIds(f).join(' ');
            return _questionIds(f).toList();
          })())
              .then((r) {
            // An ask the feed lists already counts in its needs-you items, with questions or not: only the others add.
            final counted = _feedIds(f).toSet();
            f.setCoreAsks(r.$2.where((a) => !counted.contains(a.requestId)).length);
            if (mounted) setState(() => _core[f.host.id] = r);
          }),
      ]);

  /// The request ids of every ask [f]'s needs-you items count.
  static Iterable<String> _feedIds(HostFeed f) => [
        for (final item in f.needsYouItems)
          if (item.action?.requestId case final id?) id
      ];

  /// The request ids of [f]'s counted asks that carry questions: they are answered as structured questions.
  static Iterable<String> _questionIds(HostFeed f) => [
        for (final item in f.needsYouItems)
          if (item.action case final i? when i.humanQuestions.isNotEmpty && i.requestId != null) i.requestId!
      ];

  Future<void> _loadHandoffs() => Future.wait([
        for (final f in _feeds)
          f.api.queueHistory(null, limit: 100).then((items) {
            if (mounted) setState(() => _handoffs[f.host.id] = items);
          }, onError: (Object _) {}), // An offline host keeps its last messages.
      ]);

  Future<void> _refresh() async {
    await Future.wait([for (final f in _feeds) f.refresh()]);
    await Future.wait([for (final f in _feeds) f.refreshMessages(force: true), _loadHandoffs(), _loadCore()]);
  }

  String _key(Host host, Seat seat) => '${host.id}|${chatKey(seat)}';

  /// Reads [seat]'s ask from its cached log when it's new or its log moved.
  void _wantPending(HostFeed f, Seat seat) {
    final key = _key(f.host, seat);
    final sig = '${seat.needsInputReason}|${seat.waitingSince}|${f.lastMessages[chatKey(seat)]?.at}';
    if (_pendingFor[key] == sig) return;
    _pendingFor[key] = sig;
    PendingAsk.load(f.host, seat).then((p) {
      if (mounted && _pendingFor[key] == sig) setState(() => _pending[key] = p);
    });
  }

  /// The card was answered and the seat still reports that ask: hidden until it asks something else.
  bool _justAnswered(String key, Seat seat) {
    final a = _answered[key];
    if (a == null) return false;
    if (askMoved(seat, a.$2, a.$1) || DateTime.now().difference(a.$1) > const Duration(seconds: 30)) {
      _answered.remove(key);
      return false;
    }
    return true;
  }

  /// Open agent: its conversation (a runtime without one: its terminal).
  void _openSeat(Host host, String rigName, Seat seat, {bool quiet = false}) {
    useHost(context, host);
    detailNavigator(context).push(MaterialPageRoute(
      builder: (_) => seat.isClaude
          ? ChatScreen(rigName: rigName, seat: seat, asChat: true, quiet: quiet)
          : TerminalScreen(target: SeatTarget(rigName, seat), quiet: quiet),
    ));
  }

  void _openLoose(HostFeed f, LooseAgent a) {
    useHost(context, f.host);
    openLooseAgent(detailNavigator(context), a, f.rigs, chat: true);
  }

  static String? _folder(String? cwd) =>
      cwd == null ? null : folderName(cwd);

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    _syncFeeds(store.hosts);
    final k = Tokens.of(context);
    final body = ListenableBuilder(
        listenable: _merged,
        builder: (context, _) {
          final now = DateTime.now();
          final feeds = _feeds;
          final many = feeds.length > 1;

          // The same list the tab badge counts.
          final entries = <(String, Widget Function())>[];
          // hashCode is not unique: the nth item with the same one gets '#n', so two cards never share a key.
          final attentionSeen = <String, int>{};
          for (final f in feeds) {
            for (final item in f.needsYouItems) {
              if (item.action case final i?) {
                // An ask with questions is shown below, as a structured question that can be answered.
                // So is one the Core app lists, questions in the feed or not: one card per ask.
                if (i.requestId != null &&
                    (i.humanQuestions.isNotEmpty || (_core[f.host.id]?.$2 ?? const <CoreAsk>[]).any((a) => a.requestId == i.requestId))) {
                  continue;
                }
                final base = 'attention|${f.host.id}|${i.hashCode}';
                final n = attentionSeen.update(base, (c) => c + 1, ifAbsent: () => 0);
                entries.add((n == 0 ? base : '$base#$n', () => _attentionCard(f, i)));
                continue;
              }
              final s = item.seat ?? item.loose!.toSeat();
              final key = _key(f.host, s);
              if (_justAnswered(key, s)) continue;
              _wantPending(f, s);
              entries.add((
                key,
                () => item.seat != null ? _seatCard(f, item.rig!, s) : _looseCard(f, item.loose!, s)
              ));
            }
          }

          // Structured questions follow the permission cards; a host that can't show them says why in one line.
          for (final f in feeds) {
            // The feed lists asks the last Core read wasn't for (it loaded after, or new ones came): read them now.
            if (_coreFor[f.host.id] case final was? when was != _feedIds(f).join(' ')) {
              _coreFor[f.host.id] = _feedIds(f).join(' ');
              WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _loadCore() : null);
            }
            final app = _core[f.host.id]?.$1;
            final read = _core[f.host.id]?.$2 ?? const <CoreAsk>[];
            // Every counted ask with questions has a card: from the feed, read-only, until the Core app has read it.
            final listed = [
              ...read,
              for (final item in f.needsYouItems)
                if (item.action case final i? when i.requestId != null && !read.any((a) => a.requestId == i.requestId))
                  if (CoreAsk.fromAttention(i) case final a?) a,
            ];
            final shown = [...listed, for (final t in _tracked.entries) if (t.key.startsWith('${f.host.id}|') && !listed.any((a) => t.key == '${f.host.id}|${a.requestId}')) t.value];
            for (final a in shown) {
              if (!_askOrder.contains('${f.host.id}|${a.requestId}')) _askOrder.add('${f.host.id}|${a.requestId}');
            }
            shown.sort((a, b) => _askOrder.indexOf('${f.host.id}|${a.requestId}').compareTo(_askOrder.indexOf('${f.host.id}|${b.requestId}')));
            for (final a in shown) {
              final target = attentionTarget(f.rigs, a.asker.isEmpty ? null : a.asker);
              entries.add((
                'ask|${f.host.id}|${a.requestId}',
                () => Padding(
                    key: ValueKey('pad|${f.host.id}|${a.requestId}'),
                    padding: const EdgeInsets.only(bottom: 12),
                    child: CoreAskCard(
                      key: ValueKey('ask|${f.host.id}|${a.requestId}'),
                      ask: a,
                      answeringAs: app?.actor,
                      unread: app?.unread[a.requestId] == null
                          ? null
                          : 'Couldn\'t load this question from ${f.host.name}: ${app!.unread[a.requestId]}.',
                      onRetry: _loadCore,
                      where: target == null
                          ? f.host.name
                          : _where(f.host, target.$2.cwd, target.$1.isEmpty ? null : f.host.rigLabel(target.$1)),
                      onOpen: target == null
                          ? null
                          : () {
                              questionsOnOpen(target.$2, a.requestId);
                              _openSeat(f.host, target.$1, target.$2, quiet: hasQuestions(target.$2));
                            },
                      onSubmit: app == null || app.state != CoreAppState.ready
                          ? null
                          : (answer) async {
                              final r = await submitCoreAnswer(AppScope.read(context), f.host, a, answer);
                              if (r.outcome == AnswerOutcome.recorded && r.complete) _tracked['${f.host.id}|${a.requestId}'] = a;
                              return r;
                            },
                      onChanged: _loadCore,
                      loadSaved: () => savedCoreAnswer(AppScope.read(context), f.host, a),
                    ))
              ));
            }
          }
          // An answered card stays on screen but is no longer waiting: the counts leave it out, as the badge does.
          final waiting = entries.length - [for (final f in feeds) for (final t in _tracked.keys) if (t.startsWith('${f.host.id}|') && !(_core[f.host.id]?.$2 ?? const <CoreAsk>[]).any((a) => t == '${f.host.id}|${a.requestId}')) t].length;
          final coreNote = [for (final f in feeds) if (_core[f.host.id] case (final app, _)? when app.state == CoreAppState.noPerson || app.state == CoreAppState.failed) (f, app)].firstOrNull;
          final handoffs = ([
            for (final f in feeds)
              for (final i in _handoffs[f.host.id] ?? const <QueueItem>[]) (i, f)
          ]..sort((a, b) => (b.$1.updated ?? b.$1.created ?? DateTime(0)).compareTo(a.$1.updated ?? a.$1.created ?? DateTime(0))))
              .take(20);
          if (widget.embedded) {
            if (_reportedEmpty != entries.isEmpty) {
              _reportedEmpty = entries.isEmpty;
              WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? widget.onEmpty?.call(entries.isEmpty) : null);
            }
            if (entries.isEmpty) return const SizedBox.shrink();
            final more = entries.length - widget.embeddedMax;
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              AnimatedCards(cards: [for (final (key, card) in entries.take(widget.embeddedMax)) (key, card())]),
              if (more > 0)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(onPressed: () => inboxRequests.value++, child: Text('$more more ${more == 1 ? 'needs' : 'need'} you ›')),
                ),
            ]);
          }
          final list = PageColumn(
              maxWidth: 720,
              alignment: Alignment.topLeft,
              child: RefreshIndicator(
                onRefresh: _refresh,
                child: ListView(
                  padding: EdgeInsets.fromLTRB(isDesktop ? 20 : 16, 16, isDesktop ? 20 : 16, 24),
                  children: [
                    if (coreNote case (final f, final app)) CoreAppNote(app, host: many ? f.host.name : null),
                    // Cards come and go with an animation (a new one grows in, one that is answered folds away).
                    if (entries.isNotEmpty) AnimatedCards(cards: [for (final (key, card) in entries) (key, card())]),
                    // A computer that doesn't answer is named below what needs you: nothing on it can be answered until it does.
                    for (final f in feeds)
                      if (f.error != null) _offline(k, f),
                    if (entries.isEmpty && feeds.every((f) => f.loaded) && (toastProblems.value.isNotEmpty || handoffs.isNotEmpty || coreNote != null || feeds.any((f) => f.error != null)))
                      Padding(padding: const EdgeInsets.only(bottom: 18), child: Text('Nothing needs you', style: TextStyle(fontSize: kText, color: k.muted))),
                    // Problems the app toasted, still here after the toast went.
                    if (toastProblems.value case final problems when problems.isNotEmpty) ...[
                      _label(k, 'Problems · ${problems.length}', shape: Status.failed),
                      BorderedList(children: [
                        for (final p in problems)
                          RowTile(
                            leading: const StatusShape(Status.failed, size: 10, semantics: false),
                            title: p.message,
                            meta: agoPhrase(p.at, now),
                            minHeight: 48,
                            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                              if (p.action case final a?)
                                TextButton(
                                  onPressed: () {
                                    toastProblems.value = [for (final q in toastProblems.value) if (q != p) q];
                                    p.onAction?.call();
                                  },
                                  child: Text(a),
                                ),
                              IconButton(
                                tooltip: 'Clear',
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: () =>
                                    toastProblems.value = [for (final q in toastProblems.value) if (q != p) q],
                              ),
                            ]),
                          ),
                      ]),
                      const SizedBox(height: 18),
                    ],
                    if (entries.isEmpty && toastProblems.value.isEmpty && handoffs.isEmpty && !feeds.every((f) => f.loaded))
                      Padding(
                        padding: const EdgeInsets.all(28),
                        child: Center(child: Text('Loading…', textAlign: TextAlign.center, style: TextStyle(color: k.muted))),
                      ),
                    if (handoffs.isNotEmpty) ...[
                      _label(k, 'Task changes'),
                      BorderedList(children: [
                        for (final (i, f) in handoffs)
                          _TaskChange(
                            i,
                            yours: {for (final id in _feedIds(f)) id},
                            onTap: () {
                              useHost(context, f.host);
                              showHandoff(context, i);
                            },
                          ),
                      ]),
                    ],
                  ],
                ),
              ));
          final empty = entries.isEmpty && coreNote == null && toastProblems.value.isEmpty && handoffs.isEmpty && feeds.every((f) => f.loaded);
          if (widget.onEmpty != null && empty != _reportedEmpty) {
            _reportedEmpty = empty;
            WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? widget.onEmpty?.call(empty) : null);
          }
          return Column(children: [
            PageHeader(
              title: 'Needs you',
              // The cards stay where they are until answered (the ask order is kept), so that is the one promise made.
              subtitle: waiting == 0 ? null : Text('$waiting ${waiting == 1 ? 'thing is' : 'things are'} waiting. Each stays where it is until you answer.'),
            ),
            Expanded(
              // The page names a computer that doesn't answer; the Teams home already does, so that alone brings no column.
              child: empty && feeds.every((f) => f.error == null)
                  ? const EmptyNote('Nothing needs you', 'Agents that wait for an answer or a permission show up here.')
                  : list,
            ),
          ]);
        },
    );
    return widget.embedded ? body : Scaffold(body: body);
  }

  Widget _offline(Tokens k, HostFeed f) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(children: [
          const StatusShape(Status.unreachable, size: 10, semantics: false),
          const SizedBox(width: 8),
          Expanded(child: Text('${f.host.name} is offline', style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: Status.failed.color(k)))),
          TextButton(onPressed: () => f.refresh(), child: const Text('Retry')),
        ]),
      );

  /// The kit's section label, as on every other page, with the state's shape before it.
  Widget _label(Tokens k, String text, {Status? shape, Widget? trailing}) => SectionLabel(text,
      leading: shape == null ? null : StatusShape(shape, size: 10, semantics: false), trailing: trailing);

  /// "homelab, app, conveyor": the computer first, so you know where a command will run.
  static String _where(Host host, String? cwd, [String? team]) =>
      [host.name, if (_folder(cwd) case final p?) p, if (team != null) team].join(', ');

  Widget _seatCard(HostFeed f, RigWithSeats r, Seat s) {
    final key = _key(f.host, s);
    return NeedsYouCard(
      key: ValueKey(key),
      host: f.host,
      seat: s,
      where: _where(f.host, r.primaryCwd ?? s.cwd, f.host.rigLabel(r.rig.name)),
      age: s.waitingSince,
      pending: _pending[key],
      onOpen: () => _openSeat(f.host, r.rig.name, s),
      onAnswered: () => setState(() => _answered[key] = (DateTime.now(), askSig(s))),
    );
  }

  Widget _looseCard(HostFeed f, LooseAgent a, Seat s) {
    final key = _key(f.host, s);
    return NeedsYouCard(
      key: ValueKey(key),
      host: f.host,
      seat: s,
      loose: a,
      where: _where(f.host, a.cwd, 'no team'),
      age: a.since ?? a.heardAt,
      pending: _pending[key],
      onOpen: () => _openLoose(f, a),
      onAnswered: () => setState(() => _answered[key] = (DateTime.now(), askSig(s))),
    );
  }

  Widget _attentionCard(HostFeed f, AttentionItem i) {
    final role = i.asker?.split('@').first;
    final rigName = askerRig(i.asker);
    final wants = switch (i.answerVerb) {
      'answer' => 'asked you something',
      'approve' => 'needs approval',
      'resolve' => 'is blocked',
      _ => 'needs you',
    };
    final target = attentionTarget(f.rigs, i.asker);
    return RequestCard(
      title: '${role ?? 'An agent'} $wants',
      where: _where(f.host, i.projectRoot, rigName),
      age: i.at == null ? null : ago(i.at),
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(i.summary, style: TextStyle(fontSize: kText, height: 1.45)),
        if (target case (final rig, final seat))
          OpenAgent(onPressed: () => _openSeat(f.host, rig, seat)),
        if (personReplyBoxOn(f, f.api, i) case final box?) Padding(padding: const EdgeInsets.only(top: 10), child: box),
      ]),
    );
  }
}

/// Asks for a free-text reply to a waiting seat; the text, or null.
Future<String?> askReply(BuildContext context, String session) =>
    inputSheet(context, title: 'Reply to $session', action: 'Send', lines: 2);

/// One task in "Task changes": the Work card's edge, shape and state word in its colour, then the age of its last change, the
/// agent (whoever is not you) and the team. The age comes before agent and team so a narrow phone cuts only the team.
class _TaskChange extends StatelessWidget {
  const _TaskChange(this.q, {required this.yours, required this.onTap});
  final QueueItem q;
  final Set<String> yours;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final you = forYou(q, yours);
    final tone = rowStatus(q, yours);
    final colors = boardColors(k, q, tone);
    final word = you ? 'for you' : q.state.replaceAll('-', ' ');
    final person = OpenRigClient.isPerson(q.destinationSession);
    final who = (person ? q.sourceSession : q.destinationSession)?.split('@');
    final title = q.summary.isEmpty ? q.id : q.summary;
    final row = RowTile(
      minHeight: 52,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      openLabel: '$title, $word',
      onTap: onTap,
      leading: SizedBox(width: 14, child: boardMark(context, q, tone)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, height: 1.3, color: isOpenQueueState(q.state) ? null : k.muted)),
        Text.rich(
          TextSpan(children: [
            TextSpan(text: word, style: TextStyle(color: colors.word ?? k.muted, fontWeight: you ? FontWeight.w600 : null)),
            TextSpan(text: [
              '',
              if (q.updated != null) ago(q.updated),
              if (who != null) ...[who.first, if (who.length > 1) who.last],
            ].join(' · ')),
          ]),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: kSmall, color: k.muted),
        ),
      ]),
    );
    return Stack(children: [
      Material(color: colors.fill ?? Colors.transparent, child: row),
      if (colors.edge != null) Positioned(left: 0, top: 0, bottom: 0, width: 3, child: ColoredBox(color: colors.edge!)),
    ]);
  }
}
