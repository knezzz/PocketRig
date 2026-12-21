import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../api/openrig_client.dart';
import '../../data/event_refetch.dart';
import '../../data/host_store.dart' show isDesktop;
import '../../main.dart' show AppScope;
import '../../models.dart';
import '../common.dart' show shownNow;
import '../theme.dart' show compactAction;
import 'work_queue_screen.dart' show isOpenQueueState;
import 'queue_actions.dart';
import 'queue_board.dart' show showQueueCard;
import 'graph_panel.dart';
import 'rig_graph.dart';
import 'rig_graph_phone.dart';

/// Whether [e] can change the graph's tasks of the rig named [rigName]: a task made, picked up, put back, handed off or moved to
/// another state. [shown] is the shown tasks' summaries by id: an event about one of them counts whoever made it (the daemon, a
/// person or another rig move tasks too), and so does one between two of the rig's sessions (they end in `@rig`). A move to the
/// state it is in counts only when the summary is not the shown one (an edit changes the chip); the watchdog sends 25 000 others.
bool movesGraphTask(RigEvent e, String rigName, [Map<String, String> shown = const {}]) {
  if (!const {'queue.created', 'queue.claimed', 'queue.unclaimed', 'queue.handed_off', 'queue.updated'}.contains(e.type)) return false;
  final id = e.data['qitemId'];
  final known = id is String && shown.containsKey(id);
  if (e.type == 'queue.updated' && e.data['fromState'] == e.data['toState']) {
    // as QueueItem.summary is cut: its first line, 140 characters, '' when there is none
    return known && QueueItem.fromJson({'summary': e.data['summary']}).summary != shown[id];
  }
  if (known) return true;
  return [for (final k in const ['sourceSession', 'destinationSession', 'fromSession', 'toSession', 'actorSession']) e.data[k]]
      .any((s) => s is String && s.endsWith('@$rigName'));
}

/// [RigGraph] with its tasks kept live: read on open and again after the daemon's events about them (250 ms after the first, at
/// most once every 2 s), and every 30 s in case an event was missed. Until the first read, and if a read fails, it draws [queue]
/// (the page's own open tasks), so a slow or failed read leaves what is shown.
class RigGraphLive extends StatefulWidget {
  const RigGraphLive({super.key, required this.rig, required this.seats, required this.topology, required this.queue, required this.onOpen, this.onMore, this.height});

  /// The height the Mac graph has to centre itself in (null: it does not centre).
  final double? height;
  final Rig rig;
  final List<Seat> seats;
  final RigTopology? topology;
  final List<QueueItem> queue;
  final void Function(Seat) onOpen;
  final void Function(Seat)? onMore;

  @override
  State<RigGraphLive> createState() => _RigGraphLiveState();
}

class _RigGraphLiveState extends State<RigGraphLive> {
  List<QueueItem>? _tasks;
  OpenRigClient? _api;
  StreamSubscription<RigEvent>? _sub;
  late final EventRefetch _refetch = EventRefetch(_read);
  Timer? _safety;
  bool _reading = false;
  bool _again = false;

  /// The tasks as shown, for a task's details opened from a chip to follow.
  late final _live = ValueNotifier<List<QueueItem>>(widget.queue);

  /// A seat tapped: the floating panel beside it (a bottom sheet on a phone).
  void _peekAt(Seat seat, Rect? at) => showGraphPanel(context, rigName: widget.rig.name, seat: seat, anchor: at, onOpen: widget.onOpen);

  /// A chip's task: the card the Work tab opens, with its Reassign…, Mark done… and Open <owner>; an ask is answered on its agent's page.
  void _openTask(QueueItem q) => showQueueCard(context, id: q.id, live: _live, actions: _cardActions, onAnswer: _answer, yours: const {});

  Seat? _ownerOf(String? session) => widget.seats.where((s) => s.sessionName == session).firstOrNull;

  Widget _cardActions(QueueItem item) {
    final owner = _ownerOf(item.destinationSession);
    return Row(children: [
      if (isOpenQueueState(item.state)) ...[
        OutlinedButton(onPressed: () => reassignItem(context, widget.rig, item, onDone: _refetch.poke), style: compactAction, child: const Text('Reassign…')),
        const SizedBox(width: 8),
        OutlinedButton(onPressed: () => markItemDone(context, item, onDone: _refetch.poke), style: compactAction, child: const Text('Mark done…')),
      ],
      const Spacer(),
      if (owner != null) FilledButton(onPressed: () => widget.onOpen(owner), style: compactAction, child: Text('Open ${owner.logicalId}')),
    ]);
  }

  void _answer(QueueItem q) {
    final asker = _ownerOf(q.sourceSession);
    if (asker != null) widget.onOpen(asker);
  }

  @override
  void didUpdateWidget(RigGraphLive old) {
    super.didUpdateWidget(old);
    if (_tasks == null && !identical(old.queue, widget.queue)) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _live.value = widget.queue : null);
  }

  @override
  void initState() {
    super.initState();
    _safety = Timer.periodic(const Duration(seconds: 30), (_) => _refetch.poke());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final t = TickerMode.getValuesNotifier(context);
    if (!identical(t, _tickers)) {
      _tickers?.removeListener(_onTickers);
      _tickers = t..addListener(_onTickers);
    }
    final api = AppScope.clientOf(context);
    if (identical(api, _api)) return;
    _sub?.cancel();
    _api = api;
    _tasks = null;
    _sub = api?.live.stream.listen((e) {
      if (movesGraphTask(e, widget.rig.name, {for (final q in _tasks ?? widget.queue) q.id: q.summary})) _refetch.poke();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _read() : null);
  }

  ValueListenable<TickerModeData>? _tickers;

  /// A read was skipped while the graph was hidden.
  bool _missed = false;

  void _onTickers() {
    if (_missed && mounted && _tickers?.value.enabled == true) {
      _missed = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _read() : null);
    }
  }

  Future<void> _read() async {
    final api = _api;
    if (api == null) return;
    if (!shownNow(context)) {
      _missed = true; // read when the tab shows again
      return;
    }
    if (_reading) {
      _again = true; // an event came during a read: read once more after it
      return;
    }
    _reading = true;
    try {
      final tasks = await api.queueGraph(widget.rig.name);
      if (mounted && identical(api, _api)) {
        setState(() => _tasks = tasks);
        _live.value = tasks;
      }
    } catch (_) {
      // The next event or the 30 s read tries again; what is shown stays.
    } finally {
      _reading = false;
      if (_again && mounted) {
        _again = false;
        _refetch.poke(); // through the gap: a slow daemon is not read back to back
      }
    }
  }

  @override
  void dispose() {
    _tickers?.removeListener(_onTickers);
    _sub?.cancel();
    _safety?.cancel();
    _refetch.dispose();
    _live.dispose();
    super.dispose();
  }

  /// The Mac: the wide graph, always, fitted to the page's width (down to a readable size, then it pans). The phone: the seats as cards.
  @override
  Widget build(BuildContext context) {
    final queue = _tasks ?? widget.queue;
    return isDesktop
        ? ValueListenableBuilder<double>(
            valueListenable: graphPanelDock,
            // Docked, the panel holds the window's right edge: the graph fits what is left.
            builder: (context, dock, _) => Padding(padding: EdgeInsets.only(right: dock), child: RigGraph(seats: widget.seats, topology: widget.topology, queue: queue, onOpen: widget.onOpen, onMore: widget.onMore, onTask: _openTask, onPeek: _peekAt, settled: _tasks != null, height: widget.height, fitAll: dock > 0)))
        : PhoneGraph(
            seats: widget.seats,
            topology: widget.topology,
            queue: queue,
            onOpen: widget.onOpen,
            onMore: widget.onMore,
            onPeek: _peekAt,
            onTask: _openTask,
            height: widget.height);
  }
}
