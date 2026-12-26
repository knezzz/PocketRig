import 'dart:math' show max;
import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;

import '../../api/openrig_client.dart' show OpenRigClient;
import '../../data/host_store.dart' show isDesktop;
import '../../main.dart';
import '../../models.dart';
import '../common.dart';
import '../inbox/person_reply.dart' show PersonReplyBox, personReplyBoxFor;
import '../full_message.dart';
import '../kit.dart';
import '../status_shape.dart';
import '../theme.dart';

/// The board's four columns (docs/queue-board-2026-12-13.md, decision 8).
enum BoardColumn {
  todo('To do', 'To do', 'Nothing is waiting to be picked up'),
  inProgress('In progress', 'In progress', 'No one is working on a task'),
  blocked('Blocked', 'Blocked', 'Nothing is blocked'),
  done('Done today', 'Done', 'Nothing finished today');

  const BoardColumn(this.label, this.short, this.empty);
  final String label;

  /// The phone's tab.
  final String short;

  /// The one line in an empty column.
  final String empty;
}

bool _open(String state) => const {'pending', 'in-progress', 'blocked'}.contains(state);
/// The seat name of a session address ("lead@rig" → "lead"), "someone" when there is none: the one such function.
String seatName(String? session) => session?.split('@').first ?? 'someone';

/// An open row to a person's address that is an ask, not an FYI update: in Waiting, whoever it asks.
bool personAsk(QueueItem q) => _open(q.state) && OpenRigClient.isPerson(q.destinationSession) && q.humanIntent != 'update';

/// An ask this person can answer: its id is in their Needs you feed ([yours], as the Questions tab's openAsksOf reads it).
/// Amber, with Answer. Any other ask to a person reads "Waiting for <person>". [yours] null: not known (the feed's read of
/// the asks failed), so no ask is drawn as anyone's.
bool forYou(QueueItem q, Set<String>? yours) =>
    (personAsk(q) || _open(q.state) && (q.waitsOnPerson || OpenRigClient.isPerson(q.blockedOn))) && (yours?.contains(q.id) ?? false);

/// "You" in a card's words: an open row in [yours], or a closed row to a person's address.
/// shortcut: a closed row to another person still reads "you" (no feed holds closed asks); name them once the rows say who.
bool toYou(QueueItem q, Set<String>? yours) =>
    OpenRigClient.isPerson(q.destinationSession) && ((yours?.contains(q.id) ?? false) || !_open(q.state));

/// Who [q] is for, in words: "you", the seat or person, or "a person" for an ask while [yours] is not known.
String _to(QueueItem q, Set<String>? yours) => toYou(q, yours)
    ? 'you'
    : yours == null && personAsk(q)
        ? 'a person'
        : seatName(q.destinationSession);

/// The column [q] is in at [now], or null when it is off the board (closed more than 24 hours ago).
BoardColumn? boardColumn(QueueItem q, DateTime now, [Set<String>? yours]) {
  // Blocked holds the asks to a person (the ones for this person first, amber, with Answer) and the rows waiting on something else.
  if (personAsk(q)) return BoardColumn.blocked;
  return switch (q.state) {
    'pending' => BoardColumn.todo,
    'in-progress' => BoardColumn.inProgress,
    'blocked' => BoardColumn.blocked,
    _ => q.updated != null && now.difference(q.updated!) <= const Duration(hours: 24) ? BoardColumn.done : null,
  };
}

/// The status word the task sheet writes: true to the row (a pending one is not picked up; an update to the person is for them),
/// where the board's column groups them as In progress.
String sheetStatus(QueueItem q, BoardColumn column) {
  if (_open(q.state) && OpenRigClient.isPerson(q.destinationSession) && q.humanIntent == 'update') return 'Update for you';
  if (q.state == 'pending') return 'Not picked up';
  return column.label;
}

/// "12 min", "2 h", "3 d": a card's time.
String span(DateTime? from, DateTime now) {
  if (from == null) return '';
  final d = now.difference(from);
  if (d.inMinutes < 60) return '${d.inMinutes < 1 ? 1 : d.inMinutes} min';
  if (d.inHours < 24) return '${d.inHours} h';
  return '${d.inDays} d';
}


/// A card's one line of current state, its tone, and the age at its right (empty when the line says the time itself).
typedef StateLine = ({String text, Status tone, String age});

/// The words for a gate a blocked row waits on: `external:…`, `auth:…`, `fold:…`.
String _gate(String ref) => switch (ref.split(':').first) {
      'external' => 'On an outside event',
      'auth' => 'On a sign-in',
      'fold' => 'On a fold',
      _ => 'On $ref',
    };

/// The label of the first option the person chose, from the row's own questions; null when it can't be read.
String? chosenLabel(QueueItem q) {
  for (final MapEntry(:key, :value) in q.humanAnswers.entries) {
    final pick = value is Map ? (value['optionId'] ?? value['id']) : value;
    final question = q.humanQuestions.whereType<Map>().where((m) => '${m['id']}' == key).firstOrNull;
    final options = question?['options'];
    final option = options is List ? options.whereType<Map>().where((o) => '${o['id']}' == '$pick').firstOrNull : null;
    if (option != null) return '${option['label'] ?? pick}';
  }
  return null;
}

/// The one status a row is in, which its state line, mark and card tint all follow. Red is for what went wrong (failed, denied); a row
/// waiting on another item or an outside wait is waiting (grey), on the person (or on an ask to them: [QueueItem.waitsOnPerson]) it is
/// amber, like an ask for you.
Status rowStatus(QueueItem q, Set<String>? yours) {
  if (forYou(q, yours)) return Status.needsYou;
  if (personAsk(q)) return Status.idle; // another person's ask, or whose is not known yet
  if (q.state == 'failed' || q.state == 'denied' || q.closureReason == 'denied') return Status.failed;
  switch (q.state) {
    case 'pending':
      return Status.idle;
    case 'in-progress':
      return Status.working;
    case 'blocked':
      return Status.idle; // amber is only for an ask in your own feed (forYou), above
  }
  if (q.state == 'handed-off' || q.closureReason == 'handed_off_to') return Status.idle;
  return Status.stopped;
}

/// The word a row's state is written as: a blocked row is waiting (on an item, an outside wait or the person), not broken.
String stateWord(QueueItem q) => q.state == 'blocked' ? 'waiting' : q.state.replaceAll('-', ' ');

/// The word a row's chip and line show: the same word is the same look, so amber (it waits on the person) says so, whatever the state.
String rowWord(QueueItem q, Set<String>? yours) =>
    forYou(q, yours) ? 'for you' : rowStatus(q, yours) == Status.needsYou ? 'waits on you' : stateWord(q);

/// The current-state line (the spec's table). [byId] finds the row a blocked one waits on.
StateLine stateLine(QueueItem q, Map<String, QueueItem> byId, DateTime now, [Set<String>? yours = const {}]) {
  final st = rowStatus(q, yours);
  if (forYou(q, yours)) return (text: 'Waiting for you, ${span(q.created, now)}', tone: st, age: '');
  if (personAsk(q)) {
    // Not known whose: a line that names no one, so it never has to change to "you".
    return (text: yours == null ? 'Waiting for an answer' : 'Waiting for ${seatName(q.destinationSession)}', tone: st, age: span(q.created, now));
  }
  switch (q.state) {
    case 'pending':
      return (text: 'Not picked up', tone: st, age: span(q.created, now));
    case 'in-progress':
      return (text: '${seatName(q.destinationSession)}, for ${span(q.claimedAt ?? q.updated, now)}', tone: st, age: '');
    case 'blocked':
      final on = q.blockedOn;
      final age = span(q.updated, now);
      if (on == null) return (text: 'Waiting', tone: st, age: age);
      if (OpenRigClient.isPerson(on)) return (text: 'Waiting on an answer', tone: st, age: age);
      if (on.contains(':')) return (text: _gate(on), tone: st, age: age);
      final row = byId[on];
      if (row != null && OpenRigClient.isPerson(row.destinationSession)) {
        return (text: 'Waiting on an answer', tone: st, age: age); // the ask is its own card beside it: no repeated title
      }
      final wake = q.wakeAt != null && q.wakeAt!.isAfter(now) ? ', wakes in ${span(now, q.wakeAt!)}' : '';
      return (text: 'On ${row?.summary ?? on}$wake', tone: st, age: age);
  }
  final age = span(q.updated, now);
  final reason = q.closureReason;
  if (q.state == 'failed') {
    final why = q.resolution?.split('\n').first.trim();
    return (text: why == null || why.isEmpty ? 'Failed' : 'Failed: $why', tone: st, age: age);
  }
  if (q.state == 'canceled' || reason == 'canceled') return (text: 'Canceled', tone: st, age: age);
  if (q.state == 'denied' || reason == 'denied') return (text: 'Denied', tone: st, age: age);
  if (q.state == 'handed-off' || reason == 'handed_off_to') {
    return (text: q.handedOffTo != null ? 'Handed to ${seatName(q.handedOffTo)}' : 'Handed off', tone: st, age: age);
  }
  if (q.humanAnswers.isNotEmpty) {
    final label = chosenLabel(q);
    return (text: label != null ? 'You chose $label' : 'Answered', tone: st, age: age);
  }
  return (text: 'Done', tone: st, age: age);
}

/// The card's status mark, in the agent status colours: waiting for you, in progress (the working arc), blocked or failed,
/// pending (the idle dot), canceled, and done (a check, not the working arc).
Widget? boardMark(BuildContext context, QueueItem q, Status tone) {
  final k = Tokens.of(context);
  if (tone == Status.needsYou) return const StatusShape(Status.needsYou, size: 14);
  if (tone == Status.failed) return const StatusShape(Status.failed, size: 14);
  if (q.state == 'in-progress') return const StatusShape(Status.working, size: 14);
  if (q.state == 'blocked' || q.state == 'pending') return const StatusShape(Status.idle, size: 14);
  if (q.state == 'canceled' || q.closureReason == 'canceled') return const StatusShape(Status.stopped, size: 14);
  if (q.state == 'done') return Icon(Icons.check, size: 16, color: k.muted, semanticLabel: q.humanAnswers.isEmpty ? 'Done' : 'Answered');
  return null;
}

/// One task as a row (Needs you's task changes, the Closed list): its status mark, the title, then the state words in their
/// colour and the rest ([tail]: age, who, team) quiet. A tap opens the task. [words] replace the state word (Project status says
/// what a blocked row waits on); [trailing] sits at the right end (its Answer).
class TaskRow extends StatelessWidget {
  const TaskRow(this.q, {super.key, required this.yours, required this.onTap, this.tail = const [], this.words, this.trailing});
  final String? words;
  final Widget? trailing;
  final QueueItem q;
  final Set<String>? yours;
  final VoidCallback onTap;
  final List<String> tail;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final you = forYou(q, yours);
    final tone = rowStatus(q, yours);
    final word = words ?? rowWord(q, yours);
    final title = q.summary.isEmpty ? q.id : q.summary;
    final row = RowTile(
      minHeight: 52,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      openLabel: '$title, $word',
      onTap: onTap,
      leading: SizedBox(width: 14, child: boardMark(context, q, tone)),
      trailing: trailing,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, height: 1.3, color: _open(q.state) ? null : k.muted)),
        Text.rich(
          TextSpan(children: [
            TextSpan(text: word, style: TextStyle(color: statusInk(tone, k), fontWeight: you ? FontWeight.w600 : null)),
            if (tail.isNotEmpty) TextSpan(text: ' · ${tail.join(' · ')}'),
          ]),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: kSmall, color: k.muted),
        ),
      ]),
    );
    // Needs you keeps its look; in progress and failed are washed like the board's cards.
    return _open(q.state) || q.state == 'failed' ? Material(color: you ? Colors.transparent : tone.wash(k, Colors.transparent, color: tone == Status.failed ? k.removed : null), child: row) : row;
  }
}

/// The mission chip: the slice when there is one, else the mission, shortened to its prefix and last two parts (OPR.99.0.5.3 →
/// OPR.5.3), the full id its tooltip.
({String short, String full})? missionChip(QueueItem q) {
  final full = q.tag('slice') ?? q.tag('mission');
  if (full == null) return null;
  final p = full.split('.');
  return (short: p.length <= 3 ? full : '${p.first}.${p[p.length - 2]}.${p.last}', full: full);
}

/// Who the card is from and to: "lead to builder", "lead to you", or just the owner when the sender is the owner.
String fromTo(QueueItem q, [Set<String>? yours = const {}]) {
  final to = _to(q, yours);
  if (q.sourceSession == null || q.sourceSession == q.destinationSession) return to;
  return '${seatName(q.sourceSession)} to $to';
}

/// The narrowest a board column is drawn.
const boardColumnMin = 220.0;

/// From this width the board is four columns side by side, each at least [boardColumnMin] (the page's 20 px sides and three
/// 14 px gaps added). Narrower, one column at a time, as tabs: a board that scrolls sideways hid its last column ('Done today') unseen.
const boardColumnsFrom = 4 * boardColumnMin + 2 * 20 + 3 * 14;

/// The board: [items] in four columns (one at a time, as tabs, below [boardColumnsFrom]). [onOpen] opens a card; [onAnswer] a card's
/// Answer; [onOlder] the closed rows past Done today's 20.
class QueueBoard extends StatefulWidget {
  const QueueBoard({
    super.key,
    required this.items,
    required this.onOpen,
    required this.onAnswer,
    required this.onOlder,
    this.now,
    this.yours = const {},
  });

  final List<QueueItem> items;

  /// The ask ids in this person's Needs you feed: see [forYou]. Null: not known.
  final Set<String>? yours;
  final void Function(QueueItem) onOpen, onAnswer;
  final VoidCallback onOlder;

  /// Pinned by tests.
  final DateTime? now;

  @override
  State<QueueBoard> createState() => _QueueBoardState();
}

class _QueueBoardState extends State<QueueBoard> {
  /// Each card's column at the last build, to see which moved.
  final _was = <String, BoardColumn>{};

  /// Cards that moved in the last refresh, lit on `selected` for a second.
  final _moved = <String>{};
  Timer? _unlight;

  /// The phone's chosen column.
  BoardColumn? _tab;

  @override
  void dispose() {
    _unlight?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(QueueBoard old) {
    super.didUpdateWidget(old);
    if (identical(old.items, widget.items)) return;
    final now = widget.now ?? appNow();
    final moved = <String>{
      for (final q in widget.items)
        if (_was[q.id] case final was? when was != boardColumn(q, now, widget.yours)) q.id
    };
    if (moved.isEmpty) return;
    _moved.addAll(moved);
    _unlight?.cancel();
    _unlight = Timer(const Duration(seconds: 1), () {
      if (mounted) setState(_moved.clear);
    });
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.now ?? appNow();
    final byId = {for (final q in widget.items) q.id: q};
    final cols = {for (final c in BoardColumn.values) c: <QueueItem>[]};
    _was.clear();
    for (final q in widget.items) {
      final c = boardColumn(q, now, widget.yours);
      if (c == null) continue;
      _was[q.id] = c;
      cols[c]!.add(q);
    }
    for (final list in cols.values) {
      // By creation, newest first: a card never moves because its status changed (amber says who it is for, not where it sits).
      list.sort((a, b) => (b.created ?? b.updated ?? DateTime(0)).compareTo(a.created ?? a.updated ?? DateTime(0)));
    }
    // Blocked: what waits on this person on top (stable, so each group keeps its order).
    cols[BoardColumn.blocked]!.sort((a, b) => (forYou(a, widget.yours) ? 0 : 1).compareTo(forYou(b, widget.yours) ? 0 : 1));
    final done = cols[BoardColumn.done]!;
    final closed = widget.items.where((q) => !_open(q.state)).length;
    final older = closed - (done.length > 20 ? 20 : done.length);
    if (done.length > 20) cols[BoardColumn.done] = done.sublist(0, 20);
    final counts = {for (final c in BoardColumn.values) c: c == BoardColumn.done ? done.length : cols[c]!.length};

    Widget column(BoardColumn c, {required bool phone}) {
      final k = Tokens.of(context);
      final cards = cols[c]!;
      final more = c == BoardColumn.done && older > 0
          ? Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: widget.onOlder, style: compactAction, child: Text('Show $older older')),
            )
          : null;
      final children = <Widget>[
        if (cards.isEmpty) ..._emptyLines(context, c, phone: phone),
        for (final q in cards)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _Moving(
              key: ValueKey(q.id),
              moved: _moved.contains(q.id),
              child: QueueCard(
                yours: widget.yours,
                q: q,
                line: stateLine(q, byId, now, widget.yours),
                column: c,
                lit: _moved.contains(q.id),
                onTap: () => widget.onOpen(q),
                onAnswer: () => widget.onAnswer(q),
              ),
            ),
          ),
        if (more != null) more,
      ];
      if (phone) return ListView(padding: const EdgeInsets.fromLTRB(20, 12, 20, 24), children: children);
      return DecoratedBox(
        decoration: BoxDecoration(color: k.fill, borderRadius: BorderRadius.circular(kRadius)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
            child: Semantics(
              header: true,
              child: Row(children: [
                Expanded(
                    child: Text(c.label,
                        style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: c == BoardColumn.blocked && counts[c]! > 0 && cols[c]!.any((q) => forYou(q, widget.yours)) ? k.wait : null))),
                Text('${counts[c]}', style: TextStyle(fontSize: kText, color: k.muted)),
              ]),
            ),
          ),
          Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(10, 0, 10, 12), children: children)),
        ]),
      );
    }

    return LayoutBuilder(builder: (context, box) {
      if (box.maxWidth >= boardColumnsFrom) {
        final cols = [
          for (final c in BoardColumn.values) ...[
            if (c != BoardColumn.values.first) const SizedBox(width: 14),
            Expanded(child: column(c, phone: false)),
          ],
        ];
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: cols),
        );
      }
      // The phone: the four as count chips over one column; it opens on Waiting for you when anything waits, else In progress.
      final tab = _tab ??= cols[BoardColumn.blocked]!.any((q) => forYou(q, widget.yours))
          ? BoardColumn.blocked
          : cols[BoardColumn.inProgress]!.isNotEmpty || cols[BoardColumn.todo]!.isEmpty ? BoardColumn.inProgress : BoardColumn.todo;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
          // One row when the four fit; else two and two (never three and one).
          child: LayoutBuilder(builder: (context, box) {
            final pills = [
              for (final c in BoardColumn.values)
                FilterPill(c.short, count: counts[c], selected: c == tab, amberCount: c == BoardColumn.blocked ? cols[c]!.where((q) => forYou(q, widget.yours)).length : 0, onTap: () => setState(() => _tab = c)),
            ];
            if (box.maxWidth >= 340 * max(1.0, MediaQuery.textScalerOf(context).scale(10) / 10)) return Wrap(spacing: 3, runSpacing: 0, children: pills);
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 3, children: pills.sublist(0, 2)),
              Wrap(spacing: 3, children: pills.sublist(2)),
            ]);
          }),
        ),
        Expanded(child: column(tab, phone: true)),
      ]);
    });
  }

  /// An empty column's line; on the phone a second line says where the work comes from.
  List<Widget> _emptyLines(BuildContext context, BoardColumn c, {required bool phone}) {
    final k = Tokens.of(context);
    if (!phone) return [Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Text(c.empty, style: TextStyle(fontSize: kText, color: k.muted)))];
    final where = switch (c) {
      BoardColumn.todo => 'Tasks wait here until an agent picks one up.',
      BoardColumn.inProgress => 'Tasks move here when someone adds one or an agent picks one up.',
      BoardColumn.blocked => 'Tasks move here when they wait on something else, or on you.',
      BoardColumn.done => 'Tasks move here when they finish.',
    };
    return [
      Text(c.empty, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600)),
      const SizedBox(height: 4),
      Text(where, style: TextStyle(fontSize: kText, color: k.muted)),
    ];
  }
}

/// A card that just moved: it fades and slides in (200 ms); with Reduce Motion it just appears.
class _Moving extends StatelessWidget {
  const _Moving({super.key, required this.moved, required this.child});
  final bool moved;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!moved || MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: kMotion,
      curve: kEaseOut,
      builder: (_, t, c) => Opacity(opacity: t, child: Transform.translate(offset: Offset(0, (1 - t) * -12), child: c)),
      child: child,
    );
  }
}

/// One card: its status mark, the title (with Urgent / Critical at the right), one line of state words and age, and Answer at the
/// right when it waits for you. A card is washed with its status (amber for you, green in progress, red failed; waiting stays plain).
class QueueCard extends StatelessWidget {
  const QueueCard(
      {super.key, required this.q, required this.line, required this.column, required this.onTap, required this.onAnswer, this.lit = false, this.yours = const {}});
  final Set<String>? yours;
  final QueueItem q;
  final StateLine line;
  final BoardColumn column;
  final VoidCallback onTap, onAnswer;
  final bool lit;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final you = forYou(q, yours); // 'On your answer' is amber too, but only an ask for you has Answer
    final amber = line.tone == Status.needsYou;
    final mark = boardMark(context, q, line.tone);
    final urgent = q.priority == 'urgent' || q.priority == 'critical';
    final done = !_open(q.state);
    final open = !done || q.state == 'failed';
    final edge = line.tone == Status.failed ? k.removed : line.tone.edge(k);
    final subStyle = TextStyle(fontSize: kSmall, color: amber ? k.wait : (open ? statusInk(line.tone, k) : k.muted));
    return Semantics(
      button: true,
      label: [q.summary, column.label, line.text, if (line.age.isNotEmpty) line.age].join(', '),
      excludeSemantics: true,
      onTap: onTap,
      customSemanticsActions: you ? {const CustomSemanticsAction(label: 'Answer'): onAnswer} : null,
      child: Material(
        color: lit ? k.selected : (amber ? k.waitFill : (open ? line.tone.wash(k, k.surface, color: edge) : k.surface)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kCardRadius), side: BorderSide(color: amber ? k.waitLine : (open ? edge ?? k.border : k.border))),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: LayoutBuilder(builder: (context, box) {
            // Under 260 the title would not fit beside Answer: Answer goes on its own line at the bottom right.
            final stacked = you && box.maxWidth < 260;
            final answer = TextButton(onPressed: onAnswer, style: compactAction, child: const Text('Answer', style: TextStyle(fontWeight: FontWeight.w500)));
            return Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (mark != null) ...[Padding(padding: const EdgeInsets.only(top: 2), child: mark), const SizedBox(width: 10)],
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      // A title wraps, never an ellipsis.
                      Expanded(
                        child: Text(q.summary.isEmpty ? q.id : q.summary,
                            style: TextStyle(fontSize: kText, fontWeight: FontWeight.w500, height: 1.35, color: done ? k.muted : null)),
                      ),
                      if (urgent) ...[
                        const SizedBox(width: 8),
                        BoardTag(q.priority == 'critical' ? 'Critical' : 'Urgent', color: k.ink, solid: q.priority == 'critical'),
                      ],
                    ]),
                    const SizedBox(height: 2),
                    // One line of state words and age: two at most on the Mac, one on the phone, cut with an ellipsis.
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Flexible(child: Text(line.text, maxLines: isDesktop ? 2 : 1, overflow: TextOverflow.ellipsis, style: subStyle)),
                      if (line.age.isNotEmpty) Text(' · ${line.age}', style: subStyle),
                    ]),
                    if (stacked) Align(alignment: Alignment.centerRight, child: answer),
                  ]),
                ),
                if (you && !stacked) answer,
              ]),
            );
          }),
        ),
      ),
    );
  }
}

/// A small outlined chip: priority, mission, a column's name in the dialog. [solid] (Critical): filled with [color], its label in the
/// ground, bold: the same shape as Urgent's outline, stronger, with no colour needed (red is for what failed).
class BoardTag extends StatelessWidget {
  const BoardTag(this.text, {super.key, this.color, this.solid = false});
  final String text;
  final Color? color;
  final bool solid;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return Container(
      height: isDesktop ? 20 : 24,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(color: solid ? color : null, border: Border.all(color: color ?? k.border), borderRadius: BorderRadius.circular(12)),
      // Hugs its text: centred up and down only, so a Wrap's width never stretches the chip.
      child: Center(widthFactor: 1, child: Text(text, style: TextStyle(fontSize: kSmall, color: solid ? k.ground : color ?? k.muted, fontWeight: solid ? FontWeight.w700 : null))),
    );
  }
}

/// A card opened: a dialog over the board on the Mac (Esc closes it), the sheet on the phone. [live] is the board's rows as
/// they refresh, so the dialog's state chip follows a card that moves while it is open.
Future<void> showQueueCard(
  BuildContext context, {
  required String id,
  required ValueListenable<List<QueueItem>> live,
  required Widget Function(QueueItem) actions,
  required void Function(QueueItem) onAnswer,
  Set<String>? yours = const {},
}) {
  // Read here, where the board is: a dialog's own context may be above the app's scope.
  final api = AppScope.clientOf(context);
  Widget body(ScrollController? scroll) => ValueListenableBuilder<List<QueueItem>>(
        valueListenable: live,
        builder: (context, items, _) {
          final q = items.where((i) => i.id == id).firstOrNull;
          if (q == null) {
            return Padding(
              padding: const EdgeInsets.all(20),
              child: Row(children: [
                Expanded(child: Text('This task is no longer on the board.', style: TextStyle(fontSize: kText, color: Tokens.of(context).muted))),
                TextButton(onPressed: () => Navigator.of(context).maybePop(), style: compactAction, child: const Text('Close')),
              ]),
            );
          }
          return QueueCardDetail(
            key: ValueKey(id),
            q: q,
            byId: {for (final i in items) i.id: i},
            controller: scroll,
            api: api,
            yours: yours,
            actions: actions(q),
            onAnswer: () => onAnswer(q),
            onShow: (other) {
              Navigator.of(context).pop();
              showQueueCard(context, id: other.id, live: live, actions: actions, onAnswer: onAnswer, yours: yours);
            },
          );
        },
      );
  if (isDesktop) {
    return showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kDialogRadius), side: BorderSide(color: Tokens.of(context).border)),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 600, maxHeight: MediaQuery.sizeOf(context).height - 140),
          child: body(null),
        ),
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => SafeArea(
      top: false,
      child: DraggableScrollableSheet(expand: false, initialChildSize: 0.75, maxChildSize: 0.95, builder: (_, scroll) => body(scroll)),
    ),
  );
}

/// What the dialog and the sheet show: the title and chips, Owner / From / Waiting on / Wakes / Asked you, the message, the
/// history (read when it opens), and the actions.
class QueueCardDetail extends StatefulWidget {
  const QueueCardDetail({
    super.key,
    required this.q,
    required this.byId,
    required this.actions,
    required this.onAnswer,
    required this.onShow,
    this.controller,
    this.now,
    this.api,
    this.yours = const {},
  });
  final QueueItem q;
  final Set<String>? yours;
  final Map<String, QueueItem> byId;

  /// The daemon client, when the opener has it; else the scope's.
  final OpenRigClient? api;
  final Widget actions;
  final VoidCallback onAnswer;
  final void Function(QueueItem) onShow;
  final ScrollController? controller;
  final DateTime? now;

  @override
  State<QueueCardDetail> createState() => _QueueCardDetailState();
}

class _QueueCardDetailState extends State<QueueCardDetail> {
  List<QueueTransition>? _history;
  QueueMessage? _message; // the whole summary and body, read with the history: the board's rows carry them cut
  String? _error;
  String? _readFor;
  final _replyFocus = FocusNode();
  final _replyKey = GlobalKey();

  @override
  void dispose() {
    _replyFocus.dispose();
    super.dispose();
  }

  /// Answer: the sheet's own reply field, scrolled into view with the cursor in it; no other screen opens.
  void _toReply() {
    final c = _replyKey.currentContext;
    if (c != null) Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 200));
    _replyFocus.requestFocus();
  }

  void _read() {
    final q = widget.q;
    // Read again when the row changes (a card that moves while open gets its new step).
    final mark = '${q.id}/${q.state}/${q.updated}';
    if (_readFor == mark) return;
    _readFor = mark;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final api = widget.api ?? AppScope.clientOf(context);
      if (api == null) return;
      readQueueMessage(api, q.id).then((m) {
        if (mounted && m != null) setState(() => _message = m);
      }, onError: (_) {}); // failed: the row's own words stand
      try {
        final h = await api.queueTransitions(q.id);
        if (mounted) setState(() => _history = h);
      } catch (e) {
        if (mounted) setState(() => _error = e.toString());
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    _read();
    final k = Tokens.of(context);
    final q = widget.q;
    final now = widget.now ?? appNow();
    final column = boardColumn(q, now, widget.yours);
    final owner = seatName(q.destinationSession);
    final blocker = q.state == 'blocked' && q.blockedOn != null ? widget.byId[q.blockedOn] : null;
    String hm(DateTime t) => '${t.toLocal().hour.toString().padLeft(2, '0')}:${t.toLocal().minute.toString().padLeft(2, '0')}';
    Widget row(String label, String value, {Widget? trailing}) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(value, style: TextStyle(fontSize: kText, color: k.muted)),
              ]),
            ),
            if (trailing != null) trailing,
          ]),
        );
    final reply = personReplyBoxFor(context, q, focus: _replyFocus);
    // The whole words once read; the row's own (cut) ones until then.
    final title = _message != null && _message!.summary.isNotEmpty ? _message!.summary : q.summary;
    final message = _message != null && _message!.body.isNotEmpty ? _message!.body : q.body.isNotEmpty ? q.body : title;
    final firstAsk = q.humanQuestions.whereType<Map>().firstOrNull;
    final rows = [
      row('Owner', toYou(q, widget.yours) || (widget.yours == null && personAsk(q))
          ? _to(q, widget.yours)
          : q.state == 'pending'
              ? '$owner, not picked up yet'
              : q.claimedAt != null && _open(q.state)
                  ? '$owner, since ${hm(q.claimedAt!)}'
                  : owner),
      row('From', '${seatName(q.sourceSession)}${q.created != null ? ', ${span(q.created, now)} ago' : ''}'),
      if (q.state == 'blocked' && q.blockedOn != null)
        blocker != null
            ? row('Waiting on', '${blocker.summary} (${fromTo(blocker).split(' to ').last}, ${blocker.state.replaceAll('-', ' ')})',
                trailing: TextButton(onPressed: () => widget.onShow(blocker), style: compactAction, child: const Text('Show')))
            : row('Waiting on', OpenRigClient.isPerson(q.blockedOn) ? 'your answer' : q.blockedOn!.contains(':') ? '${_gate(q.blockedOn!).substring(3)} (${q.blockedOn})' : q.blockedOn!),
      if (_open(q.state) && q.wakeAt != null && q.wakeAt!.isAfter(now))
        row('Wakes', '${seatName(q.wakeOwner)} in ${span(now, q.wakeAt!)}, at ${hm(q.wakeAt!)}'),
      if (forYou(q, widget.yours))
        row('Asked you', firstAsk != null ? '${firstAsk['question'] ?? q.summary}' : q.summary,
            trailing: TextButton(onPressed: reply is PersonReplyBox ? _toReply : widget.onAnswer, style: compactAction, child: const Text('Answer'))),
    ];
    // The actions stay pinned under the scrolling body: a short window must not hide them.
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Flexible(
        child: ListView(
          controller: widget.controller,
          shrinkWrap: widget.controller == null,
          // ignore: deprecated_member_use
          cacheExtent: double.maxFinite, // a dozen children: the reply box is built under a long message, so Answer can scroll to it
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
          children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Text(title.isEmpty ? q.id : title, style: TextStyle(fontSize: isDesktop || title.length > 60 ? 18 : 22, fontWeight: FontWeight.w600))),
          if (isDesktop)
            IconButton(tooltip: 'Close', icon: const Icon(Icons.close, size: 16), onPressed: () => Navigator.of(context).maybePop()),
        ]),
        const SizedBox(height: 12),
        if (column != null) ...[
          // The card's own mark and words: where the task is, in its status colour.
          Row(children: [
            if (boardMark(context, q, rowStatus(q, widget.yours)) case final mark?) ...[mark, const SizedBox(width: 8)],
            Text(sheetStatus(q, column), style: TextStyle(fontSize: kText, fontWeight: FontWeight.w500, color: statusInk(rowStatus(q, widget.yours), k))),
          ]),
          const SizedBox(height: 8),
        ],
        Wrap(spacing: 6, runSpacing: 6, children: [
          // The slice when there is one, else the mission.
          if (q.tag('slice') ?? q.tag('mission') case final m?) BoardTag(m),
          BoardTag(switch (q.priority) { 'urgent' => 'Urgent', 'critical' => 'Critical', _ => 'Routine' },
              color: q.priority == 'urgent' || q.priority == 'critical' ? k.ink : null, solid: q.priority == 'critical'),
        ]),
        const SizedBox(height: 12),
        BorderedList(children: rows),
        const SizedBox(height: 16),
        Text('Message', style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        MessageText(message),
        // A row for the person is answered here too, through the same box as Needs you.
        if (reply != null) Padding(key: _replyKey, padding: const EdgeInsets.only(top: 16), child: reply),
        if (q.tags.where((t) => !t.startsWith('mission:') && !t.startsWith('slice:')).toList() case final other when other.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(spacing: 6, runSpacing: 6, children: [for (final t in other) BoardTag(t)]),
        ],
        const SizedBox(height: 16),
        Text('History', style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        if (_error != null) ErrorBanner(_error!, color: k.removed),
        if (_history == null && _error == null) const LinearProgressIndicator(),
        if (_history case final h? when h.isNotEmpty)
          BorderedList(children: [
            for (final t in h.reversed) row(historyWhat(t, q, widget.yours), '${seatName(t.actor)}, ${t.at == null ? '' : '${span(t.at, now)} ago'}'),
          ]),
          ],
        ),
      ),
      DecoratedBox(
        decoration: BoxDecoration(border: Border(top: BorderSide(color: k.border))),
        child: Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 16), child: widget.actions),
      ),
    ]);
  }
}

/// A history step in words: "Created for reviewer", "Picked up", "Waiting", "Done", with the step's own note when it says more.
String historyWhat(QueueTransition t, QueueItem q, [Set<String>? yours = const {}]) {
  final note = t.note;
  final base = switch (t.state) {
    _ when note != null && note.startsWith('created') => 'Created for ${_to(q, yours)}',
    'pending' => 'Waiting to be picked up',
    'in-progress' => 'Picked up',
    'blocked' => 'Waiting',
    'done' => 'Done',
    'failed' => 'Failed',
    'canceled' => 'Canceled',
    'denied' => 'Denied',
    'handed-off' => 'Handed off',
    final s => s,
  };
  return note == null || note.startsWith('created') || note == 'claimed' ? base : '$base: $note';
}
