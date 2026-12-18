import 'package:flutter/material.dart';

import '../../main.dart';
import '../inbox/person_reply.dart' show personReplyBoxFor;
import '../../api/openrig_client.dart' show OpenRigClient;
import '../../models.dart';
import '../common.dart';
import '../kit.dart';
import '../page_column.dart';
import '../status_shape.dart';
import '../theme.dart';
import 'package:flutter/foundation.dart' show setEquals;

import '../../data/fleet.dart' show HostFeed, fleet;
import '../../terminal/transport.dart' show SeatTarget;
import '../agent_panels.dart' show hasQuestions;
import '../agent_panels_sheet.dart' show questionsOnOpen;
import '../chat_screen.dart' show ChatScreen;
import '../desktop_shell.dart' show detailNavigator;
import '../terminal_screen.dart' show TerminalScreen;
import 'add_to_queue_sheet.dart';
import 'queue_actions.dart';
import 'queue_board.dart';
import 'rig_chat.dart' show HandoffDetail, RigChatMessage, showHandoff;

/// States an item can still move out of.
bool isOpenQueueState(String state) => const {'pending', 'in-progress', 'blocked'}.contains(state);

/// A queue item's state as a status shape (a work item, not an agent, so nothing spins): in progress is ok, blocked or
/// failed is failed, pending is idle, anything closed is stopped.
Status queueStatus(String state) => switch (state) {
      'in-progress' => Status.ok,
      'failed' => Status.failed,
      'blocked' || 'pending' => Status.idle,
      _ => Status.stopped,
    };

String _who(String? session) => session?.split('@').first ?? 'someone';

/// One queue item: its state's shape, the summary, and "from → to · state ·
/// urgent · 40m". Tap opens its full text and history.
class QueueRow extends StatelessWidget {
  const QueueRow(this.q, {super.key, this.onTap, this.selected = false});
  final QueueItem q;

  /// A wide Work page selects the item for its detail pane; by default a tap opens the sheet.
  final VoidCallback? onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final state = stateWord(q);
    final tone = rowStatus(q, null); // the same rule as the board: waiting is grey, on the person amber, red only for failed
    final bad = tone == Status.failed;
    // Opens a sheet, not a screen: no ›.
    final row = RowTile(
      minHeight: 52,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      openLabel: '${q.summary.isEmpty ? q.id : q.summary}, $state',
      onTap: onTap ?? () => showHandoff(context, q),
      leading: StatusShape(tone == Status.working ? Status.ok : tone, size: 10, semantics: false),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(q.summary.isEmpty ? q.id : q.summary,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, height: 1.3)),
        Text.rich(
          TextSpan(children: [
            TextSpan(
                text: [
              if (q.sourceSession != null)
                '${_who(q.sourceSession)} → ${_who(q.destinationSession)}'
              else if (q.ownerLogicalId != null)
                q.ownerLogicalId!,
              '',
            ].join(' · ')),
            TextSpan(text: state, style: bad ? TextStyle(color: k.removed) : null),
            TextSpan(
                text: [
              '',
              if (q.priority == 'urgent' || q.priority == 'critical') q.priority!,
              if (q.updated != null) ago(q.updated),
            ].join(' · ')),
          ]),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: kSmall, color: k.muted),
        ),
      ]),
    );
    return selected ? ColoredBox(color: k.fill, child: row) : row;
  }
}

/// The rig's work: Board (the queue as four columns, docs/queue-board-2026-12-13.md) and Handoffs (the same items read as the
/// seats' conversation, newest at the bottom, every item). A card opens as a dialog on the Mac, a sheet on the phone.
class WorkScreen extends StatefulWidget {
  const WorkScreen({super.key, required this.rig, this.initialTab = 0, this.embedded = false});
  final Rig rig;

  /// In the rig page's Work tab: no page header of its own (its Board | Handoffs switch and + sit in a bar).
  final bool embedded;

  /// 0 Board, 1 Handoffs.
  final int initialTab;
  @override
  State<WorkScreen> createState() => _WorkScreenState();
}

class _WorkScreenState extends State<WorkScreen> with Polling {
  /// The board's rows (every open one, and those changed today); null until read.
  List<QueueItem>? _items;

  /// Handoffs' rows: the history, newest first, with closed ones; read when Handoffs shows.
  List<QueueItem>? _history;
  String? _error;
  late int _tab = widget.initialTab;

  /// The board's rows as they refresh, for a card's dialog that stays open while its card moves.
  final _live = ValueNotifier<List<QueueItem>>(const []);

  /// Board filters: one agent (rows it sent or owns) and one mission or slice; null is everyone, all missions.
  String? _agent, _mission;

  /// The item the wide Handoffs page shows in its detail pane (the first one until another is chosen).
  String? _sel;

  @override
  Duration get every => const Duration(seconds: 30);
  @override
  Duration get slowEvery => const Duration(seconds: 60);
  @override
  bool wants(RigEvent e) => e.rigId == widget.rig.id && e.type.startsWith('queue.');

  /// The host's feed, watched for its Needs you asks ([_yours]).
  HostFeed? _feed;

  /// The asks this person can answer, as last read from [_feed]; null while not known (loading, or the read failed).
  Set<String>? _yoursNow = const {};

  /// The feed's read of the asks failed: the board says so, with Retry, and draws no ask as anyone's.
  bool _asksFailed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final host = AppScope.read(context).active;
    final feed = host == null ? null : fleet.feedFor(host);
    if (!identical(feed, _feed)) {
      _feed?.removeListener(_onFeed);
      _feed = feed?..addListener(_onFeed);
      _yoursNow = _yours();
      _asksFailed = _failed();
    }
  }

  /// The ids of asks to a person that the feed had not listed when it was last read again for them.
  final _reread = <String>{};

  /// The feed polls on its own clock, so a fresh ask can be on this board before the feed has it: read the feed once more for each
  /// such ask, so it is yours (amber) the moment Needs you has it, never grey first.
  Future<void> _rereadFor(List<QueueItem>? items) async {
    final mine = _yours();
    if (mine == null || items == null) return;
    final unseen = {for (final q in items) if (personAsk(q) && !mine.contains(q.id)) q.id}..removeAll(_reread);
    if (unseen.isEmpty) return;
    _reread.addAll(unseen);
    await Future<void>.delayed(Duration.zero); // the read that told us is still in flight: refresh() would join it
    await _feed?.refresh();
  }

  void _onFeed() {
    _rereadFor(_items).then((_) {
      if (mounted) _syncYours();
    });
    _syncYours();
  }

  void _syncYours() {
    final now = _yours();
    final was = _yoursNow;
    final failed = _failed();
    if (failed != _asksFailed || (now == null) != (was == null) || (now != null && was != null && !setEquals(now, was))) {
      setState(() {
        _yoursNow = now;
        _asksFailed = failed;
      });
    }
  }

  /// The feed's read of the asks failed, alone or with the whole read (a hung read ends as a failure at the timeout).
  bool _failed() => _feed?.attentionFailed ?? false;

  @override
  void dispose() {
    _feed?.removeListener(_onFeed);
    _live.dispose();
    super.dispose();
  }

  @override
  Future<void> load() async {
    final api = AppScope.clientOf(context);
    if (api == null) return;
    try {
      if (_tab == 1) {
        final items = await api.queueHistory(widget.rig.name, limit: 500);
        if (mounted) {
          setState(() {
            _history = items;
            _error = null;
          });
        }
        return;
      }
      final items = await api.queueBoard(widget.rig.name);
      await _rereadFor(items);
      if (mounted) {
        setState(() {
          _yoursNow = _yours();
          _asksFailed = _failed();
          _items = items;
          _error = null;
        });
        _live.value = items;
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  Future<void> _add() async {
    final api = AppScope.clientOf(context);
    if (api == null) return;
    try {
      final seats = (await api.seats(widget.rig.id)).where(canQueue).toList();
      if (!mounted) return;
      if (seats.isEmpty) return toast(context, 'No agent in ${widget.rig.name} can take queued work.');
      final agent = await showAddToQueue(context, seats: seats);
      if (agent == null || !mounted) return;
      toast(context, 'Added to $agent\'s queue');
      await load();
    } catch (e) {
      if (mounted) toast(context, e.toString());
    }
  }

  bool _passes(QueueItem q) =>
      (_agent == null || _who(q.sourceSession) == _agent || _who(q.destinationSession) == _agent) &&
      (_mission == null || q.tags.contains('mission:$_mission') || q.tags.contains('slice:$_mission'));

  /// Everyone ▾ and All missions ▾, from the rows' own agents and tags.
  List<Widget> _filters(List<QueueItem> all) {
    final agents = {
      for (final q in all)
        for (final s in [q.sourceSession, q.destinationSession])
          if (s != null && !OpenRigClient.isPerson(s)) _who(s)
    }.toList()
      ..sort();
    final missions = {
      for (final q in all)
        for (final t in q.tags)
          if (t.startsWith('mission:') || t.startsWith('slice:')) t.substring(t.indexOf(':') + 1)
    }.toList()
      ..sort();
    return [
      BoardFilter(
        label: _agent ?? 'Everyone',
        title: 'Show tasks for',
        choices: [('Everyone', null), for (final a in agents) (a, a)],
        onPick: (a) => setState(() => _agent = a),
      ),
      BoardFilter(
        label: _mission ?? 'All missions',
        title: 'Show the mission',
        choices: [('All missions', null), for (final m in missions) (m, m)],
        onPick: (m) => setState(() => _mission = m),
      ),
    ];
  }

  /// A card's actions: Reassign… and Mark done… for an open one (queue writes, each asks first; a refusal shows the daemon's
  /// message), and Open <owner> at the right.
  Widget _cardActions(QueueItem item) {
    final open = _openSeatFor(item.destinationSession);
    return Row(children: [
      if (isOpenQueueState(item.state)) ...[
        OutlinedButton(onPressed: () => reassignItem(context, widget.rig, item, onDone: load), style: compactAction, child: const Text('Reassign…')),
        const SizedBox(width: 8),
        OutlinedButton(onPressed: () => markItemDone(context, item, onDone: load), style: compactAction, child: const Text('Mark done…')),
      ],
      const Spacer(),
      if (open != null) FilledButton(onPressed: open.open, style: compactAction, child: Text(open.label)),
    ]);
  }

  void _openCard(QueueItem q) => showQueueCard(context, id: q.id, live: _live, actions: _cardActions, onAnswer: _answer, yours: _yoursNow);

  /// The asks this person can answer: the request ids in the host's Needs you feed, as the Questions tab reads them. Null
  /// while not known: the feed hasn't loaded once, or its read of the asks failed ([_failed]).
  Set<String>? _yours() {
    final feed = _feed;
    if (feed == null) return null;
    if (!feed.loaded || feed.attentionFailed) return null;
    return {
      for (final i in feed.needsYouItems)
        if (i.action?.requestId case final id?) id
    };
  }

  /// Answer: the asking agent's page, on its Questions tab at this ask (the ask's id is the row's).
  void _answer(QueueItem q) {
    final open = _openSeatFor(q.sourceSession, questions: q.id);
    if (open == null) return toast(context, 'The agent that asked isn\'t in ${widget.rig.name} any more.', kind: ToastKind.info);
    open.open();
  }

  /// Closed rows past Done today: today's list, newest first.
  void _older() {
    final closed = (_items ?? const <QueueItem>[]).where((q) => !isOpenQueueState(q.state) && _passes(q)).toList()
      ..sort((a, b) => (b.updated ?? DateTime(0)).compareTo(a.updated ?? DateTime(0)));
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        body: Column(children: [
          PageHeader(inColumn: true, overline: widget.rig.name, title: 'Closed'),
          Expanded(
            child: pageBody(ListView(padding: const EdgeInsets.fromLTRB(20, 16, 20, 28), children: [
              BorderedList(children: [for (final q in closed) QueueRow(q, onTap: () => _openCard(q))]),
            ])),
          ),
        ]),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final all = _items ?? const <QueueItem>[];
    final handoffs = _tab == 1;
    final shown = [...?_history]..sort((a, b) => (b.created ?? DateTime(0)).compareTo(a.created ?? DateTime(0)));
    final switcher = Segmented<int>(
      values: const [0, 1],
      labels: const ['Board', 'Handoffs'],
      selected: _tab,
      onChanged: (t) {
        setState(() => _tab = t);
        load();
      },
      compact: true,
      semanticLabel: 'Work view',
    );
    Widget addButton(String label) => TextButton(
          onPressed: _add,
          style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)).merge(compactAction),
          child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
        );
    final store = AppScope.of(context).active;
    final name = store?.rigLabel(widget.rig.name) ?? widget.rig.name;

    Widget board(bool wide) {
      // An ask to a person is yours or someone else's: until the feed says which, the board waits, so no card's words change.
      if (_items == null || (_yoursNow == null && !_asksFailed && _items!.any(personAsk))) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_error != null) Padding(padding: const EdgeInsets.all(16), child: ErrorBanner(_error!)),
          if (_error == null)
            Padding(padding: const EdgeInsets.all(32), child: Text('Loading tasks…', textAlign: TextAlign.center, style: TextStyle(color: k.muted))),
        ]);
      }
      if (all.isEmpty) {
        return ListView(padding: const EdgeInsets.all(32), children: [
          if (_error != null) ErrorBanner(_error!, margin: const EdgeInsets.only(bottom: 16)),
          Text('No tasks in $name yet.', textAlign: TextAlign.center, style: TextStyle(color: k.muted)),
          const SizedBox(height: 12),
          Center(child: OutlinedButton(onPressed: _add, style: compactAction, child: const Text('Add to queue'))),
        ]);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_error != null) Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 8), child: ErrorBanner(_error!)),
        // Said where the person sees it, so the asks turning theirs (or not) later follows something they saw.
        if (_asksFailed && _items!.any(personAsk))
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: ErrorBanner('Couldn\'t check which questions are yours.', margin: EdgeInsets.zero, action: 'Retry', onAction: () => _feed?.refresh()),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: load,
            notificationPredicate: (n) => n.depth == 0 && n.metrics.axis == Axis.vertical,
            child: QueueBoard(
              yours: _yoursNow,
              items: all.where(_passes).toList(),
              onOpen: _openCard,
              onAnswer: _answer,
              onOlder: _older,
              filters: wide
                  ? null
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
                      // The pickers wrap under each other when the width is short (320); Add keeps the right end.
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: _filters(all))), addButton('Add')]),
                    ),
            ),
          ),
        ),
      ]);
    }

    final body = LayoutBuilder(builder: (context, box) {
      if (!handoffs) return board(box.maxWidth >= boardColumnsFrom);
      if (box.maxWidth >= 1000) return _wide(context, box, shown);
      return pageBody(RefreshIndicator(
        onRefresh: load,
        child: _history == null || shown.isEmpty
            ? ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.all(20), children: [
                if (_error != null) ErrorBanner(_error!, margin: const EdgeInsets.only(bottom: 16)),
                if (_history == null && _error == null)
                  const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator())),
                if (_history != null)
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text('No handoffs in ${widget.rig.name} yet. Work its agents send each other shows up here.',
                        textAlign: TextAlign.center, style: TextStyle(color: k.muted)),
                  ),
              ])
            // Newest first in the list, drawn from the bottom: opens on the latest message.
            : ListView.builder(
                reverse: true,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                itemCount: shown.length + (_error != null ? 1 : 0),
                itemBuilder: (context, i) => i == shown.length
                    ? ErrorBanner(_error!, margin: const EdgeInsets.only(bottom: 12))
                    : Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: RigChatMessage(item: shown[i], onTap: () => showHandoff(context, shown[i])),
                      ),
              ),
      ));
    });
    // The bar: Board | Handoffs, then on a wide screen the board's filters, and + Add to queue at the right. Narrower, the
    // filters and Add sit over the board's tabs. Wide is the screen's own width, the board's too (a page header can be narrower).
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= (handoffs ? 1000 : boardColumnsFrom);
      final bar = Row(children: [
        switcher,
        const SizedBox(width: 8),
        if (wide && !handoffs && all.isNotEmpty) ..._filters(all),
        const Spacer(),
        if (wide || handoffs) addButton('+ Add to queue'),
      ]);
      if (widget.embedded) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 12), child: bar),
          Expanded(child: body),
        ]);
      }
      return Scaffold(
        body: Column(children: [
          PageHeader(
            inColumn: true,
            overline: widget.rig.name,
            title: 'Work',
            bottom: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [bar]),
          ),
          Expanded(child: body),
        ]),
      );
    });
  }

  /// "Open <seat>" for [session]: its seat in this rig, opened as tapping it elsewhere does (the chat for Claude, the
  /// terminal otherwise). Null when the rig has no such seat: no button.
  /// [questions]: open the agent on its Questions tab, at that ask.
  ({String label, VoidCallback open})? _openSeatFor(String? session, {String? questions}) {
    final host = AppScope.read(context).active;
    if (host == null || session == null) return null;
    final rig = fleet.feedFor(host).rigs.where((r) => r.rig.id == widget.rig.id).firstOrNull;
    final seat = rig?.seats.where((s) => s.sessionName == session && s.isAgent).firstOrNull;
    if (seat == null) return null;
    final name = widget.rig.name;
    return (
      label: 'Open ${seat.logicalId}',
      open: () {
        // Over the board's dialog (root navigator) or sheet (this one): close it first, so the agent opens in the page, not under it.
        for (final nav in {Navigator.of(context, rootNavigator: true), Navigator.of(context)}) {
          nav.popUntil((r) => r is! PopupRoute);
        }
        if (questions != null) questionsOnOpen(seat, questions); // before the push, as the tab wants
        final quiet = questions != null && hasQuestions(seat); // the tab's reply field takes the focus, not the agent page
        detailNavigator(context).push(MaterialPageRoute<void>(
            builder: (_) => seat.isClaude
                ? ChatScreen(rigName: name, seat: seat, asChat: true, quiet: quiet)
                : TerminalScreen(target: SeatTarget(name, seat), quiet: quiet)));
      },
    );
  }

  /// The wide Handoffs page: the messages at the left, the chosen one's card (at most 640) beside them; the first is chosen on
  /// load.
  Widget _wide(BuildContext context, BoxConstraints box, List<QueueItem> shown) {
    final k = Tokens.of(context);
    final current = shown.where((q) => q.id == _sel).firstOrNull ?? shown.firstOrNull;
    final listW = (box.maxWidth * 0.4).clamp(456.0, 516.0);
    final list = _history == null
        ? const Center(child: CircularProgressIndicator())
        : RefreshIndicator(
            onRefresh: load,
            child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.fromLTRB(20, 12, 20, 28), children: [
              if (_error != null) ErrorBanner(_error!, margin: const EdgeInsets.only(bottom: 16)),
              if (shown.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text('No handoffs in ${widget.rig.name} yet.', textAlign: TextAlign.center, style: TextStyle(color: k.muted)),
                )
              else
                for (final q in shown)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: DecoratedBox(
                      decoration: BoxDecoration(border: Border(left: BorderSide(width: 3, color: identical(q, current) ? k.accent : Colors.transparent))),
                      child: RigChatMessage(item: q, onTap: () => setState(() => _sel = q.id)),
                    ),
                  ),
            ]),
          );
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(width: listW, child: list),
      VerticalDivider(width: 1, color: k.border),
      Expanded(
        child: current == null
            ? Center(child: Text('Nothing open', style: TextStyle(color: k.muted)))
            : Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: k.surface, border: Border.all(color: k.border), borderRadius: BorderRadius.circular(kRadius)),
                      child: HandoffDetail(
                        key: ValueKey(current.id),
                        item: current,
                        padding: const EdgeInsets.all(16),
                        openSeat: _openSeatFor(current.destinationSession),
                        actions: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          if (personReplyBoxFor(context, current, onSent: load) case final box?) Padding(padding: const EdgeInsets.only(bottom: 8), child: box),
                          if (isOpenQueueState(current.state))
                            Wrap(spacing: 8, runSpacing: 8, children: [
                              OutlinedButton(onPressed: () => reassignItem(context, widget.rig, current, onDone: load), style: compactAction, child: const Text('Reassign…')),
                              OutlinedButton(onPressed: () => markItemDone(context, current, onDone: load), style: compactAction, child: const Text('Mark done…')),
                            ]),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
      ),
    ]);
  }
}
