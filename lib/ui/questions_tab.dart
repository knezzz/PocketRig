import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/material.dart';

import '../api/openrig_client.dart';
import '../data/agent_questions.dart';
import '../data/core_answer.dart';
import '../data/core_app.dart';
import '../data/core_ask.dart';
import '../data/fleet.dart' show HostFeed, fleet;
import '../main.dart';
import '../models.dart';
import 'common.dart' show ago, appNow;
import 'agent_panels.dart' show hasQuestions;
import 'animated_cards.dart';
import 'agent_panels_sheet.dart' show openQuestions;
import 'inbox/core_ask_card.dart';
import 'inbox/person_reply.dart' show personReplyBoxOn, repliedNow;
import 'kit.dart' show SectionLabel, navMouse;
import 'status_shape.dart';
import 'theme.dart';

/// The asks the feed shows open for [seat]: exactly what Needs you counts for it, so the two never disagree.
List<AttentionItem> openAsksOf(HostFeed? feed, Seat seat) => [
      for (final i in feed?.needsYouItems ?? const [])
        if (i.action case final a? when a.requestId != null && a.asker == seat.sessionName) a
    ];

/// The updates [seat] sent you that are still open: no answer is owed, but you may reply or dismiss them.
List<AttentionItem> openUpdatesOf(HostFeed? feed, Seat seat) => [
      for (final i in feed?.needsYouItems ?? const [])
        if (i.action case final a? when a.id.startsWith('queue-update:') && a.asker == seat.sessionName) a
    ];

/// Whether [requestId], an open ask of [seat], is a runner's permission ask (approved or denied, never replied to). False once the
/// asks are read and it is not one; true while they are not read, so no box shows and then goes.
bool permissionAsk(Host host, Seat seat, String requestId) {
  final a = SeatAsks.of(host, seat.sessionName ?? '');
  return a.total == null || a.open.any((o) => o.id == requestId && o.tags.contains('runner-permission'));
}

/// [seat]'s status, the one rule for every place a seat is drawn (icon, name, tile, graph card, tab): Needs you while it has an open
/// ask, even when its session is idle. [feed] is its computer's; without it (not known) only the session's own state counts.
Status statusOf(Seat seat, HostFeed? feed) =>
    seat.state != SeatState.failed && openAsksOf(feed, seat).isNotEmpty ? Status.needsYou : Status.of(seat.state);

/// The feed of the active computer, for a screen that draws seats of the computer it is open on.
HostFeed? activeFeedOf(BuildContext context) {
  final host = context.getInheritedWidgetOfExactType<AppScope>()?.notifier?.active;
  return host == null ? null : fleet.feedFor(host);
}

/// What [seat]'s status mark says while asks to you are open ("Waiting for you, 2 questions"); null otherwise.
String? asksSpoken(Seat seat, HostFeed? feed) {
  final n = openAsksOf(feed, seat).length;
  return n == 0 ? null : 'Waiting for you, $n ${n == 1 ? 'question' : 'questions'}';
}

/// The Questions tab's spoken label: "Questions, 25, 1 waiting for you".
String questionsSpoken(int asked, int open) => ['Questions', '${max(asked, open)}', if (open > 0) '$open waiting for you'].join(', ');

/// "3 hours ago", for a screen reader ([ago] writes "3h").
String agoSpoken(DateTime at, [DateTime? now]) {
  final d = (now ?? appNow()).difference(at);
  String n(int v, String unit) => '$v $unit${v == 1 ? '' : 's'} ago';
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return n(d.inMinutes, 'minute');
  if (d.inHours < 24) return n(d.inHours, 'hour');
  return n(d.inDays, 'day');
}

/// "25 asked, 1 waiting for you", or "None yet": the Questions rows' text.
String questionsLine(int asked, int open) =>
    asked == 0 && open == 0 ? 'None yet' : ['${asked < open ? open : asked} asked', if (open > 0) '$open waiting for you'].join(', ');

/// An agent's asks to people, from its computer's queue: how many, and the closed ones newest first. One per agent, kept
/// while the app runs, so the tab, the rows and the pill share a read.
class SeatAsks extends ChangeNotifier {
  SeatAsks._(this.host, this.session);
  final Host host;
  final String session;

  static final _all = <String, SeatAsks>{};

  /// [session]'s asks on [host], read the first time they are wanted.
  static SeatAsks of(Host host, String session) =>
      _all.putIfAbsent('${host.id}|$session', () => SeatAsks._(host, session)..load());

  /// Forgets every agent's asks (tests).
  @visibleForTesting
  static void reset() => _all.clear();

  /// Every ask, open or closed; null until the first read.
  int? total;

  /// The open asks the queue holds, newest first: those this person's feed doesn't list wait on someone else.
  List<AgentAsk> open = const [];

  /// The closed asks read so far, newest first, and how many there are in all.
  List<AgentAsk> closed = const [];
  int closedTotal = 0;

  /// The reply in words the daemon recorded on a closed ask with no answers on it (it records one as a row of its own): the newest
  /// ten are read, so the folded line says what was replied, not 'no answer recorded'. A read that found none is kept as null, so that
  /// ask is not read again on every load.
  final replies = <String, AskAnswer?>{};

  /// Why the last read failed, and when one last worked.
  String? error;
  DateTime? lastRead;
  bool loading = false;

  /// How many closed asks to show: 50 more with each Show older.
  int shown = 50;

  // shortcut: counts only the newest 1000 rows the agent sent; raise it if an agent sends more between two of its asks.
  static const _scan = 1000;

  Future<void>? _loading;

  /// Reads them again; a read already under way is joined, not repeated.
  Future<void> load() => _loading ??= _load().whenComplete(() => _loading = null);

  Future<void> _load() async {
    loading = true;
    notifyListeners();
    try {
      final api = OpenRigClient.create(host);
      _api = api;
      // The cheap read finds the asks and whom they went to; the full read, per person asked, brings their questions and answers.
      final sent = (await api.queueSent(session, limit: _scan, compact: true)).where(AgentAsk.isAsk).toList();
      final to = {for (final r in sent) '${r['destinationSession']}'};
      final full = [for (final t in to) ...await api.queueSent(session, to: t, limit: shown + 50)];
      final asks = asksOf(full);
      total = sent.length;
      closedTotal = sent.where((r) => !const {'pending', 'in-progress', 'blocked'}.contains(r['state'])).length;
      closed = [for (final a in asks) if (a.status != AskState.open) a];
      open = [for (final a in asks) if (a.status == AskState.open) a];
      error = null;
      lastRead = DateTime.now();
    } catch (e) {
      error = e is OpenRigException ? e.message : '$e';
    } finally {
      loading = false;
      notifyListeners();
    }
    // After the tab has drawn: the replies fill in when their reads land.
    unawaited(_readReplies());
  }

  OpenRigClient? _api;

  Future<void> _readReplies() async {
    final api = _api;
    if (api == null) return;
    final todo = closed.where((a) => a.answers.isEmpty && a.decided == null && !replies.containsKey(a.id)).take(10).toList();
    if (todo.isEmpty) return;
    var read = false;
    await Future.wait([
      for (final a in todo)
        api.queueDetail(a.id).then((d) {
          replies[a.id] = answersOf(d).lastOrNull; // the newest: a row parked on the person twice has two
          read = true;
        }, onError: (Object _) {}), // a failed read is tried again at the next load
    ]);
    if (read) notifyListeners();
  }

  /// Reads again when the last read is over 30 s old (an ask answered or withdrawn elsewhere moves to the history).
  /// What shows stays while it reads: [total] isn't cleared, so there's no Loading.
  bool get stale => lastRead != null && DateTime.now().difference(lastRead!) > const Duration(seconds: 30);

  void older() {
    shown += 50;
    load();
  }
}

/// The Questions tab: the agent's open asks as the Needs you cards, answerable here, then its answered and closed ones,
/// folded to two lines each. [focus]: an ask to scroll to (from Open agent on its card).
class QuestionsPanel extends StatefulWidget {
  const QuestionsPanel({super.key, required this.host, required this.seat, required this.feed, this.focus});
  final Host host;
  final Seat seat;
  final HostFeed? feed;
  final String? focus;

  @override
  State<QuestionsPanel> createState() => _QuestionsPanelState();
}

/// Forgets where the panels were scrolled (tests mount many).
@visibleForTesting
void resetQuestionsScroll() => _QuestionsPanelState._offsets.clear();

class _QuestionsPanelState extends State<QuestionsPanel> {
  late SeatAsks _asks = SeatAsks.of(widget.host, widget.seat.sessionName ?? '');
  (CoreApp, List<CoreAsk>)? _core;

  /// The ids the last Core read covered: a card draws only once it is read (or its read failed), never read-only first.
  Set<String> _coreDone = const {};
  String _coreFor = '';
  String? _unfolded;
  final _details = <String, List<AskAnswer>>{};
  final _focusKey = GlobalKey();

  /// The focused ask's reply box and its field: Answer lands on the field, not on the top of a long card.
  final _replyKey = GlobalKey();
  final _replyFocus = FocusNode();
  final _scroll = ScrollController(); // kept, so a rebuild never moves the list

  /// Where each panel's list was scrolled to, kept past this State: a parent that rebuilds the panel as a new one (a chat streaming
  /// beside it) restores it once the cards are drawn again, not clamped to the short 'Loading' list.
  static final _offsets = <String, double>{};
  String get _where => '${widget.host.id}|${widget.seat.sessionName}';
  double? _restore;
  var _tries = 0;
  String? _scrolledTo;

  @override
  void dispose() {
    _scroll.removeListener(_remember);
    _replyFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Asks answered here: their cards go at once, before the feed drops them at its next read.
  final _answered = <String>{};

  /// Request ids and addresses this person's feed has listed: once theirs, an ask never shows as someone else's, even
  /// after the feed drops it (answered elsewhere) and before the queue's read catches up.
  final _mine = <String>{};

  @override
  void didUpdateWidget(QuestionsPanel old) {
    super.didUpdateWidget(old);
    if (old.seat.sessionName != widget.seat.sessionName || old.host.id != widget.host.id) {
      _asks = SeatAsks.of(widget.host, widget.seat.sessionName ?? '');
      _core = null;
      _coreFor = '';
      _unfolded = null;
      _mine.clear();
      _settled = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => _mounted());
    }
  }

  void _remember() {
    if (_restore == null && _scroll.hasClients && _settled) _offsets[_where] = _scroll.offset;
  }

  @override
  void initState() {
    super.initState();
    _restore = widget.focus == null ? _offsets[_where] : null; // an ask asked for wins over the old place
    _scroll.addListener(_remember);
    WidgetsBinding.instance.addPostFrameCallback((_) => _mounted());
  }

  /// The Core read always runs (it says who 'you' are, even with nothing open), and the history reads again when stale
  /// or when a cached open ask isn't in the feed: it may have been answered elsewhere since.
  void _mounted() {
    if (!mounted) return;
    _loadCore();
    final listed = {for (final i in openAsksOf(widget.feed, widget.seat)) i.requestId};
    if (!_asks.stale && _asks.open.every((o) => listed.contains(o.id))) return setState(() => _settled = true);
    // Held on Loading until it lands, so the old read never shows and then changes.
    _asks.load().whenComplete(() => mounted ? setState(() => _settled = true) : null);
  }

  /// The mount's reread, if it needed one, has answered or failed.
  bool _settled = false;

  /// Reads the open asks' questions from the Core app (the Inbox's route), and the history again when an ask closed.
  void _sync(List<AttentionItem> open) {
    final ids = [for (final i in open) i.requestId!].join(' ');
    if (ids == _coreFor) return;
    final closedOne = _coreFor.isNotEmpty;
    _coreFor = ids;
    if (closedOne) WidgetsBinding.instance.addPostFrameCallback((_) => _asks.load());
    if (open.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadCore());
  }

  Future<void> _loadCore() async {
    final asked = _coreFor;
    final ids = asked.split(' ').where((s) => s.isNotEmpty).toList();
    (CoreApp, List<CoreAsk>) r;
    try {
      r = await loadCoreAsks(AppScope.read(context), widget.host, requests: ids);
    } catch (e) {
      r = (CoreApp(CoreAppState.failed, reason: '$e'), const <CoreAsk>[]);
    }
    // An older read (other ids) landing late doesn't replace a newer one.
    if (!mounted || asked != _coreFor) return;
    setState(() {
      _core = r;
      _coreDone = ids.toSet();
    });
  }

  Future<void> _unfold(AgentAsk a) async {
    setState(() => _unfolded = _unfolded == a.id ? null : a.id);
    if (_unfolded == null || _details.containsKey(a.id)) return;
    try {
      final d = await OpenRigClient.create(widget.host).queueDetail(a.id);
      if (mounted) setState(() => _details[a.id] = answersOf(d));
    } catch (_) {
      if (mounted) setState(() => _details[a.id] = const []); // failed: nobody says who, so the lines stay neutral
    }
  }

  @override
  Widget build(BuildContext context) {
    final feed = widget.feed;
    return ListenableBuilder(
      listenable: Listenable.merge([_asks, if (feed != null) feed]),
      builder: (context, _) {
        final open = openAsksOf(feed, widget.seat);
        _sync(open);
        // Once per ask asked for, when its row is built (the history may still be loading).
        if (widget.focus != null && widget.focus != _scrolledTo) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final box = _replyKey.currentContext;
            final c = box ?? _focusKey.currentContext;
            if (c == null || !mounted) return;
            _scrolledTo = widget.focus;
            Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 200));
            if (box != null) _replyFocus.requestFocus(); // the page opened for this ask doesn't autofocus its own field ([TerminalScreen.quiet])
          });
        }
        final body = _body(context, open);
        if (_restore case final r? when _settled && _core != null && _coreDone.containsAll([for (final i in open) i.requestId])) {
          // Tried at each build until the list is long enough (a long ask's text lands after the cards), five times at most.
          if (++_tries >= 5) _restore = null;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !_scroll.hasClients) return;
            final max = _scroll.position.maxScrollExtent;
            _scroll.jumpTo(r.clamp(0.0, max));
            if (max >= r) _restore = null;
          });
        }
        // ignore: deprecated_member_use
        return ListView(controller: _scroll, cacheExtent: double.maxFinite, padding: const EdgeInsets.all(12), children: body);
      },
    );
  }

  List<Widget> _body(BuildContext context, List<AttentionItem> open) {
    final k = Tokens.of(context);
    final a = _asks;
    final who = widget.seat.logicalId.split('.').last;
    final app = _core?.$1;
    final me = app?.actor;
    final muted = TextStyle(fontSize: kText, color: k.muted);
    // Nothing draws until the history and the Core app have answered or failed, so no card changes after it shows.
    if ((a.total == null && a.error == null) || _core == null || !_settled) return [Text('Loading questions…', style: muted)];
    if (a.total == null && open.isEmpty && openUpdatesOf(widget.feed, widget.seat).isEmpty) return [_offline(context, a)];
    // For you: what this person's feed lists (what the app can answer). The agent's other open asks wait on someone else.
    _mine.addAll([for (final i in open) ...[i.requestId!, if (i.recipient != null) i.recipient!], if (me != null) me]);
    final others = <String, List<AgentAsk>>{};
    // The feed's read of the asks failed: whose each open ask is can't be told, so none is drawn as anyone's (the board's rule).
    final unsorted = widget.feed?.attentionFailed ?? false;
    for (final o in unsorted ? const <AgentAsk>[] : a.open) {
      if (!_mine.contains(o.id) && !_mine.contains(o.askedOf) && !_answered.contains(o.id)) (others[o.askedOf] ??= []).add(o);
    }
    final updates = openUpdatesOf(widget.feed, widget.seat);
    if ((a.total ?? 0) == 0 && open.isEmpty && updates.isEmpty) {
      return [
        Text("$who hasn't asked you anything yet", style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: k.ink)),
        const SizedBox(height: 6),
        Text('When it sends you a question, the question and your answer stay here.', style: muted),
      ];
    }
    final read = _core?.$2 ?? const <CoreAsk>[];
    return [
      if (a.error != null) _offline(context, a),
      if (unsorted)
        Row(children: [
          Expanded(child: Text("Can't tell which questions wait for you: ${widget.host.name} didn't answer.", style: muted)),
          TextButton(onPressed: widget.feed!.refresh, child: const Text('Retry')),
        ]),
      if (open.isNotEmpty && app != null && (app.state == CoreAppState.failed || app.state == CoreAppState.noPerson))
        Row(children: [
          Expanded(child: CoreAppNote(app)),
          if (app.state == CoreAppState.failed) TextButton(onPressed: _loadCore, child: const Text('Retry')),
        ]),
      if (open.isNotEmpty) ...[
        // The heading goes with the last card answered here; the cards stay mounted, so it can fold away.
        if (open.any((i) => !_answered.contains(i.requestId) && _coreDone.contains(i.requestId))) ...[
          const SectionLabel('Waiting for you'),
          const SizedBox(height: 8),
        ],
        // An answered card folds away (the Inbox's card animation), and the ask comes in at the top of the history.
        AnimatedCards(cards: [
          for (final i in open)
            if (!_answered.contains(i.requestId) && _coreDone.contains(i.requestId))
              if (read.where((c) => c.requestId == i.requestId).firstOrNull ?? CoreAsk.fromAttention(i) case final ask?)
                ('open|${i.requestId}', _card(context, i, ask, app, me))
              else
                // A plain ask (no questions; the Core app has no content for it): its whole text from the queue row, then the reply box.
                ('open|${i.requestId}', _plainCard(i, who)),
        ]),
      ],
      if (updates.isNotEmpty) ...[
        const SectionLabel('Updates for you'),
        const SizedBox(height: 8),
        for (final u in updates)
          UpdateCard(key: ValueKey('update|${widget.host.id}|${u.id}'), feed: widget.feed!, item: u, onSent: () => unawaited(_asks.load())),
      ],
      for (final MapEntry(key: to, value: asks) in others.entries) ...[
        Padding(padding: const EdgeInsets.only(bottom: 8), child: SectionLabel('Waiting for ${to.split('@').first}')),
        for (final o in asks)
          Padding(
            key: o.id == widget.focus ? _focusKey : ValueKey('other|${o.id}'),
            padding: const EdgeInsets.only(bottom: 12),
            child: CoreAskCard(
              ask: CoreAsk(
                requestId: o.id,
                asker: o.asker,
                body: o.body.isNotEmpty ? o.body : o.summary,
                revision: null,
                episodeKey: null,
                questions: o.questions,
                answers: o.answers,
                forms: const [],
                askedPerson: o.askedOf,
                // Read-only: someone else answers it. Also keeps its options listed.
                unsupportedReason: 'Only ${to.split('@').first} can answer it.',
              ),
              answeringAs: me,
              neutral: true,
            ),
          ),
      ],
      if (a.closedTotal > 0) ...[
        Padding(padding: const EdgeInsets.only(top: 4, bottom: 8), child: SectionLabel('Answered and closed, ${a.closedTotal}')),
        DecoratedBox(
          decoration: BoxDecoration(border: Border.all(color: k.border), borderRadius: BorderRadius.circular(kRadius)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final (n, ask) in a.closed.take(a.shown).indexed) ...[
              if (n > 0) Divider(height: 1, color: k.border),
              _PastAsk(
                key: ask.id == widget.focus ? _focusKey : ValueKey('past|${ask.id}'),
                ask: ask,
                me: me,
                answer: _details[ask.id]?.firstOrNull,
                replied: _repliedOf(ask, me),
                detailDone: _details.containsKey(ask.id),
                unfolded: _unfolded == ask.id,
                onTap: () => _unfold(ask),
              ),
            ],
          ]),
        ),
        if (a.closedTotal > a.shown && a.closed.length >= a.shown)
          Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: a.loading ? null : a.older, child: Text(a.loading ? 'Loading…' : 'Show older'))),
      ],
    ];
  }

  /// The words replied on [a]: this app's own reply at once (the shared replied state), else the answer row the daemon recorded.
  AskAnswer? _repliedOf(AgentAsk a, String? me) {
    final now = repliedNow.value[a.id];
    if (now?.text case final t?) return (by: me ?? '', at: now!.at, text: t);
    return _asks.replies[a.id] ?? _details[a.id]?.lastOrNull;
  }

  Widget _card(BuildContext context, AttentionItem i, CoreAsk ask, CoreApp? app, String? me) => Padding(
        key: i.requestId == widget.focus ? _focusKey : null,
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          CoreAskCard(
          key: ValueKey('ask|${widget.host.id}|${i.requestId}'),
          ask: ask,
          answeringAs: me,
          unread: app?.unread[ask.requestId] == null ? null : "Couldn't load this question from ${widget.host.name}: ${app!.unread[ask.requestId]}.",
          onRetry: _loadCore,
          onSubmit: app == null || app.state != CoreAppState.ready
              ? null
              : (answer) async {
                  final r = await submitCoreAnswer(AppScope.read(context), widget.host, ask, answer);
                  if (r.outcome == AnswerOutcome.recorded && r.complete && mounted) {
                    setState(() => _answered.add(i.requestId!));
                    unawaited(_asks.load());
                  }
                  return r;
                },
          onChanged: _loadCore,
          loadSaved: () => savedCoreAnswer(AppScope.read(context), widget.host, ask),
          ),
          // The same reply box as Needs you: one path through the daemon. Answered, the card goes at once.
          if (widget.feed case final f? when !permissionAsk(widget.host, widget.seat, i.requestId!))
            if (personReplyBoxOn(f, f.api, i, onSent: () => _repliedHere(i), focus: i.requestId == widget.focus ? _replyFocus : null) case final box?)
              Padding(key: i.requestId == widget.focus ? _replyKey : null, padding: const EdgeInsets.only(top: 8), child: box),
        ]),
      );

  Widget _plainCard(AttentionItem i, String who) => KeyedSubtree(
        key: i.requestId == widget.focus ? _focusKey : ValueKey('plain|${widget.host.id}|${i.id}'),
        child: UpdateCard(
            feed: widget.feed!,
            item: i,
            heading: '$who asks',
            box: !permissionAsk(widget.host, widget.seat, i.requestId!),
            replyKey: i.requestId == widget.focus ? _replyKey : null,
            replyFocus: i.requestId == widget.focus ? _replyFocus : null,
            onBody: () {
              if (!mounted) return;
              if (_scrolledTo == widget.focus) _scrolledTo = null;
              setState(() {});
            },
            onSent: () => _repliedHere(i)),
      );

  void _repliedHere(AttentionItem i) {
    if (!mounted) return;
    setState(() => _answered.add(i.requestId!));
    unawaited(_asks.load());
  }

  Widget _offline(BuildContext context, SeatAsks a) {
    final k = Tokens.of(context);
    final seen = a.lastRead == null ? '' : ' Last seen ${ago(a.lastRead)} ago.';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(children: [
        Expanded(child: Text("Can't reach ${widget.host.name}.$seen", style: TextStyle(fontSize: kText, color: k.muted))),
        TextButton(onPressed: a.loading ? null : a.load, child: const Text('Retry')),
      ]),
    );
  }
}

/// An update the agent sent you, in full: its whole text (the tab scrolls), then the reply box.
class UpdateCard extends StatefulWidget {
  const UpdateCard({super.key, required this.feed, required this.item, required this.onSent, this.heading, this.box = true, this.bordered = true, this.replyKey, this.replyFocus, this.onBody});
  final HostFeed feed;
  final AttentionItem item;
  final VoidCallback onSent;

  /// A line above the text ("lead asks"), and whether the reply box shows (not on a runner's permission ask).
  final String? heading;
  final bool box;

  /// False where the card sits on a surface of its own (the graph panel): no frame round it.
  final bool bordered;

  /// Set on the ask Answer opened the tab at: the box is the scroll target and its field takes the focus.
  final GlobalKey? replyKey;
  final FocusNode? replyFocus;

  /// The full text has landed (the card grew): the tab scrolls to the box again.
  final VoidCallback? onBody;

  @override
  State<UpdateCard> createState() => _UpdateCardState();
}

class _UpdateCardState extends State<UpdateCard> {
  String? _body, _evidence;

  @override
  void initState() {
    super.initState();
    final qid = widget.item.queueId;
    if (qid == null) return; // no row to read: the summary stands
    widget.feed.api.queueDetail(qid).then((d) {
      if (mounted && d is Map && '${d['body'] ?? ''}'.isNotEmpty) {
        setState(() {
          _body = '${d['body']}';
          _evidence = d['evidenceRef'] is String && (d['evidenceRef'] as String).isNotEmpty ? d['evidenceRef'] as String : null;
        });
        widget.onBody?.call();
      }
    }, onError: (_) {}); // failed: the summary stands
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final text = _body ?? widget.item.summary;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DecoratedBox(
        decoration: BoxDecoration(border: widget.bordered ? Border.all(color: k.border) : null, borderRadius: BorderRadius.circular(kRadius)),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (widget.heading case final h?) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(h, style: TextStyle(fontSize: kSmall, fontWeight: FontWeight.w600, color: k.wait))),
            if (_body != null && widget.item.summary.isNotEmpty && widget.item.summary != _body)
              Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(widget.item.summary, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: k.ink))),
            SelectableText(text, style: TextStyle(fontSize: kText, height: 1.45, color: k.ink)),
            if (_evidence case final e?) Padding(padding: const EdgeInsets.only(top: 8), child: SelectableText('Evidence: $e', style: TextStyle(fontSize: kSmall, color: k.muted))),
            if (widget.box) if (personReplyBoxOn(widget.feed, widget.feed.api, widget.item, onSent: widget.onSent, focus: widget.replyFocus) case final box?)
              Padding(key: widget.replyKey, padding: const EdgeInsets.only(top: 10), child: box),
          ]),
        ),
      ),
    );
  }
}

/// One answered or closed ask: two lines folded; unfolded, its questions, the options with the chosen one ticked, and who
/// answered when.
class _PastAsk extends StatelessWidget {
  const _PastAsk(
      {super.key,
      required this.ask,
      required this.me,
      required this.answer,
      this.replied,
      required this.detailDone,
      required this.unfolded,
      required this.onTap});
  final AgentAsk ask;

  /// The detail read (who answered, when) has answered or failed: the lines that name them wait for it.
  final bool detailDone;
  final String? me;
  final AskAnswer? answer;

  /// What was replied in words on a row with no questions: from this app's own reply, or the answer row the daemon recorded.
  final AskAnswer? replied;
  final bool unfolded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final answered = ask.status == AskState.answered;
    final line2 = ask.line2(me: me, replied: replied); // never the detail: folding again before it lands must not change this line
    final age = ask.askedAt == null ? '' : ago(ask.askedAt);
    final state = switch (ask.status) { AskState.answered => 'answered', AskState.withdrawn => 'withdrawn', _ => 'closed' };
    final muted = TextStyle(fontSize: kText, color: k.muted);
    // "<summary>, answered, 3 hours ago, you chose <label>, collapsed": the state word in the text, not a flag read twice.
    final spokenLine = line2.startsWith('You ') ? 'you ${line2.substring(4)}' : line2;
    return Semantics(
      button: true,
      label: [ask.summary, state, if (ask.askedAt != null) agoSpoken(ask.askedAt!), spokenLine, unfolded ? 'expanded' : 'collapsed'].join(', '),
      excludeSemantics: !unfolded,
      child: Material(
        color: unfolded ? k.fill : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(
                    child: Text(ask.summary,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: k.ink))),
                const SizedBox(width: 8),
                Text(age, style: TextStyle(fontSize: kSmall, color: k.muted)),
                const SizedBox(width: 6),
                answered
                    ? Icon(Icons.check, size: 14, color: k.muted, semanticLabel: 'Answered')
                    : const StatusShape(Status.stopped, size: 10),
              ]),
              const SizedBox(height: 4),
              if (!unfolded) Text(line2, maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
              if (unfolded) ..._details(context, k),
            ]),
          ),
        ),
      ),
    );
  }

  List<Widget> _details(BuildContext context, Tokens k) {
    final muted = TextStyle(fontSize: kText, color: k.muted);
    final single = ask.questions.length == 1 ? ask.questions.first.text : null;
    return [
      if (ask.body.isNotEmpty && ask.body != single) _Body(ask.body),
      for (final q in ask.questions) ...[
        Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(q.text, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: k.ink))),
        if (ask.answers[q.id] case final Map typed when detailDone)
          Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('${_replier()}: "${typed['text'] ?? ''}"', style: TextStyle(fontSize: kText, color: k.ink))),
        for (final o in q.options) _option(k, o, chosen: ask.answers[q.id] == o.id || _decided(q, o)),
      ],
      if (detailDone) ...[
        Padding(padding: const EdgeInsets.only(top: 8), child: Text(ask.whenLine(answer: answer, me: me), style: TextStyle(fontSize: kSmall, color: k.muted))),
        if (ask.questions.isEmpty) Text(ask.line2(by: answer?.by, me: me, replied: replied), style: muted),
      ],
    ];
  }

  /// "You" when the person this app answers as replied (or nobody says who); else the replier's name.
  /// Who replied, only when the detail read says: 'Replied' when nobody does, never an assumed 'you'.
  String _replier() => switch (answer?.by) { null => 'Replied', final by when by == me => 'You replied', final by => '${by.split('@').first} replied' };

  /// Whether the person's mode chose [o] for them.
  bool _decided(CoreQuestion q, ({String id, String label, bool recommended}) o) =>
      ask.decided != null && ask.answers[q.id] == null && ask.decided!.chose.split(', ').contains(o.label);

  Widget _option(Tokens k, ({String id, String label, bool recommended}) o, {required bool chosen}) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(children: [
          SizedBox(width: 22, child: chosen ? Icon(Icons.check, size: 14, color: k.added, semanticLabel: 'Chosen') : null),
          Expanded(
              child: Text(o.label,
                  style: TextStyle(fontSize: kText, fontWeight: chosen ? FontWeight.w600 : FontWeight.w400, color: chosen ? k.ink : k.muted))),
          if (o.recommended) Text('Recommended', style: TextStyle(fontSize: kSmall, color: k.muted)),
        ]),
      );
}

/// The ask's text, up to 6 lines, then Show all.
class _Body extends StatefulWidget {
  const _Body(this.text);
  final String text;

  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final style = TextStyle(fontSize: kText, color: k.ink);
    return LayoutBuilder(builder: (context, box) {
      final tp = TextPainter(text: TextSpan(text: widget.text, style: style), maxLines: 6, textDirection: TextDirection.ltr)
        ..layout(maxWidth: box.maxWidth);
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(widget.text, maxLines: _all ? null : 6, overflow: _all ? null : TextOverflow.ellipsis, style: style),
        if (!_all && tp.didExceedMaxLines)
          TextButton(onPressed: () => setState(() => _all = true), child: const Text('Show all')),
      ]);
    });
  }
}

/// The amber line under an agent's header while it has asks open to you, whether it is idle, working or stopped: "1 question
/// waiting for you", and Answer at the right. Any tap opens the Questions tab at the first of them. Nothing otherwise.
class QuestionsWaitingLine extends StatelessWidget {
  const QuestionsWaitingLine({super.key, required this.seat});
  final Seat? seat;

  @override
  Widget build(BuildContext context) {
    final s = seat;
    final host = AppScope.read(context).active;
    if (s == null || host == null || !hasQuestions(s)) return const SizedBox.shrink();
    final feed = fleet.feedFor(host);
    return ListenableBuilder(
      listenable: feed,
      builder: (context, _) {
        final open = openAsksOf(feed, s);
        if (open.isEmpty) return const SizedBox.shrink();
        final k = Tokens.of(context);
        final text = '${open.length} ${open.length == 1 ? 'question' : 'questions'} waiting for you';
        void go() => openQuestions(context, s, focus: open.first.requestId);
        return Semantics(
          button: true,
          label: '$text. Answer',
          onTap: go,
          excludeSemantics: true,
          child: Material(
            color: k.waitFill,
            shape: Border.symmetric(horizontal: BorderSide(color: k.waitLine)),
            child: InkWell(
              onTap: go,
              child: SizedBox(
                height: navMouse() ? 40 : 48,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(children: [
                    const StatusShape(Status.needsYou, size: 12, semantics: false),
                    const SizedBox(width: 10),
                    Expanded(
                        child: Text(text,
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: k.wait))),
                    Text('Answer', style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: k.accent)),
                  ]),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
