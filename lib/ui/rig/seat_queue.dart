import 'package:flutter/material.dart';

import '../../data/fleet.dart';
import '../../main.dart' show AppScope;
import '../../models.dart';
import '../common.dart';
import '../kit.dart';
import '../theme.dart';
import 'queue_actions.dart';
import 'queue_board.dart';
import 'work_queue_screen.dart' show isOpenQueueState;

/// How many queued rows show before "+ N more".
const seatQueueRows = 5;

/// An agent's current task and queue, from the rows the Work tab reads (`queueBoard`), kept to this seat's: Current task is the row
/// it has in progress, Queue the ones waiting for it (pending or blocked), oldest first. A tap opens the card, as in Work.
/// Nothing for an agent outside a team (no queue).
class SeatQueue extends StatefulWidget {
  const SeatQueue({super.key, required this.seat});
  final Seat seat;

  @override
  State<SeatQueue> createState() => _SeatQueueState();
}

/// [items] kept to what [seat] owns: its address is the row's destination.
@visibleForTesting
List<QueueItem> seatRows(List<QueueItem> items, Seat seat, String rigName) {
  final me = {seat.sessionName, '${seat.logicalId}@$rigName'}.nonNulls;
  return [for (final q in items) if (me.contains(q.destinationSession) && isOpenQueueState(q.state)) q];
}

/// The row in progress (the oldest claimed one), or null.
@visibleForTesting
QueueItem? currentTask(List<QueueItem> rows) {
  final now = rows.where((q) => q.state == 'in-progress').toList()
    ..sort((a, b) => (a.claimedAt ?? a.updated ?? DateTime(0)).compareTo(b.claimedAt ?? b.updated ?? DateTime(0)));
  return now.firstOrNull;
}

/// The rows waiting for the seat (not the current one), oldest first.
@visibleForTesting
List<QueueItem> queuedRows(List<QueueItem> rows) =>
    [for (final q in rows) if (q.state != 'in-progress') q]..sort((a, b) => (a.created ?? DateTime(0)).compareTo(b.created ?? DateTime(0)));

class _SeatQueueState extends State<SeatQueue> with Polling {
  List<QueueItem>? _items;
  bool _failed = false;
  bool _all = false;
  final _live = ValueNotifier<List<QueueItem>>(const []);

  @override
  Duration get every => const Duration(seconds: 30);
  @override
  Duration get slowEvery => const Duration(seconds: 60);
  @override
  bool wants(RigEvent e) => e.rigId == widget.seat.rigId && e.type.startsWith('queue.');

  Rig? get _rig {
    final host = AppScope.read(context).active;
    if (host == null) return null;
    for (final r in fleet.feedFor(host).rigs) {
      if (r.rig.id == widget.seat.rigId) return r.rig;
    }
    return null;
  }

  /// The host's feed names the team: read the queue once it does, and draw again as it changes.
  HostFeed? _feed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final host = AppScope.read(context).active;
    final feed = host == null ? null : fleet.feedFor(host);
    if (identical(feed, _feed)) return;
    _feed?.removeListener(_onFeed);
    _feed = feed?..addListener(_onFeed);
  }

  void _onFeed() {
    if (_items == null && _rig != null) load();
    setState(() {});
  }

  @override
  void dispose() {
    _feed?.removeListener(_onFeed);
    _live.dispose();
    super.dispose();
  }

  @override
  Future<void> load() async {
    final api = AppScope.clientOf(context);
    final rig = _rig;
    if (api == null || rig == null) return;
    try {
      final items = await api.queueBoard(rig.name);
      if (!current(api)) return;
      setState(() {
        _items = items;
        _failed = false;
      });
      _live.value = items;
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Widget _actions(QueueItem item) {
    final rig = _rig;
    return Row(children: [
      if (rig != null && isOpenQueueState(item.state)) ...[
        OutlinedButton(onPressed: () => reassignItem(context, rig, item, onDone: load), style: compactAction, child: const Text('Reassign…')),
        const SizedBox(width: 8),
        OutlinedButton(onPressed: () => markItemDone(context, item, onDone: load), style: compactAction, child: const Text('Mark done…')),
      ],
    ]);
  }

  void _open(QueueItem q) => showQueueCard(context, id: q.id, live: _live, actions: _actions, onAnswer: (_) {}, yours: const {});

  Widget _card(QueueItem q, Map<String, QueueItem> byId, DateTime now) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        child: QueueCard(
          q: q,
          line: stateLine(q, byId, now, const {}),
          column: boardColumn(q, now, const {}) ?? BoardColumn.inProgress,
          onTap: () => _open(q),
          onAnswer: () {},
        ),
      );

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final rig = _rig;
    if (rig == null || widget.seat.nodeId == null || rig.name == 'no team') return const SizedBox.shrink();
    final note = TextStyle(fontSize: kSmall, color: k.muted);
    Widget line(String text) => Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 8), child: Text(text, style: note));
    final items = _items;
    final rows = items == null ? const <QueueItem>[] : seatRows(items, widget.seat, rig.name);
    final now = debugAgoClock ?? DateTime.now();
    final byId = {for (final q in items ?? const <QueueItem>[]) q.id: q};
    final current = currentTask(rows), queued = queuedRows(rows);
    final shown = _all ? queued : queued.take(seatQueueRows).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Padding(padding: EdgeInsets.fromLTRB(12, 12, 12, 8), child: SectionLabel('Current task')),
      if (items == null)
        line(_failed ? 'Can\'t read the queue.' : 'Reading the queue…')
      else if (current == null)
        line('No current task')
      else
        _card(current, byId, now),
      Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: SectionLabel('Queue', trailing: items == null || queued.isEmpty ? null : Text('${queued.length}', style: note))),
      if (items == null)
        line(_failed ? 'Can\'t read the queue.' : 'Reading the queue…')
      else if (queued.isEmpty)
        line('Nothing queued')
      else ...[
        for (final q in shown) _card(q, byId, now),
        if (queued.length > shown.length)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => _all = true),
                style: compactAction,
                child: Text('+ ${queued.length - shown.length} more'),
              ),
            ),
          ),
      ],
    ]);
  }
}
