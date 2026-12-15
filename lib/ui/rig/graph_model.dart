import '../../api/openrig_client.dart' show OpenRigClient;
import '../../models.dart';
import 'graph_router.dart';
import 'seat_graph.dart' show graphInput;

/// What a wire of the rig graph says. In flight and blocked are tasks being worked; next hop is one not yet picked up; past hop one
/// that has been done; needs you is a seat asking the person; spec is a link in the rig's spec (delegates to); observes is the
/// spec's watching link.
enum WireKind { flight, blocked, needsYou, next, past, spec, observes }

/// The card the person is on the other end of.
const youId = 'you';

/// A card: a seat, and the task it is on now.
class GraphCardData {
  GraphCardData(this.id, this.logicalId, this.pod, this.seat, this.task);
  final String id;
  final String logicalId;
  final int pod;
  final Seat? seat;
  final QueueItem? task;
}

class GraphWire {
  GraphWire(this.id, this.from, this.to, this.kind, {this.item, this.more = 0});
  final String id;
  final String from;
  final String to;
  final WireKind kind;

  /// The newest task on it (its chip), and how many more share the wire.
  final QueueItem? item;
  final int more;

  bool get work => kind != WireKind.spec && kind != WireKind.observes;

  /// Drawn without anyone pointing at a seat: what is happening now. The rest (the spec's links, the past hops, the observes
  /// links) show only for the seat that is hovered or selected.
  bool get live => kind == WireKind.flight || kind == WireKind.blocked || kind == WireKind.needsYou || kind == WireKind.next;

  bool shownFor(String? focus) => live || (focus != null && (from == focus || to == focus));
}

/// [pods] (in the spec's order) in the order work flows. The rule, from the spec's links only (so it never moves as tasks come and go):
/// 1. depth: the fewest delegates_to hops from a root pod (one nothing delegates to); a pod not reached is at depth 0;
/// 2. within a depth, pods that watch or work with another pod (can_observe, collaborates_with) come before the pods that do not,
///    and a pod that watches comes after the pod it watches ([watches]: a pair is (watcher, watched));
/// 3. then the spec's order.
List<String> flowOrder(List<String> pods, Iterable<(String, String)> delegates, [Iterable<(String, String)> watches = const [], Iterable<(String, String)> collaborates = const []]) {
  final next = {for (final p in pods) p: <String>{}};
  final hasParent = <String>{};
  for (final (a, b) in delegates) {
    if (a == b || !next.containsKey(a) || !next.containsKey(b)) continue;
    next[a]!.add(b);
    hasParent.add(b);
  }
  final depth = <String, int>{};
  final queue = [for (final p in pods) if (!hasParent.contains(p)) p];
  if (queue.isEmpty && pods.isNotEmpty) queue.add(pods.first);
  for (final r in queue) {
    depth[r] = 0;
  }
  for (var i = 0; i < queue.length; i++) {
    for (final n in next[queue[i]]!) {
      if (depth.containsKey(n)) continue;
      depth[n] = depth[queue[i]]! + 1;
      queue.add(n);
    }
  }
  final w = [for (final (a, b) in watches) if (a != b && next.containsKey(a) && next.containsKey(b)) (a, b)];
  final related = {for (final (a, b) in [...w, ...collaborates]) ...{a, b}};
  final out = <String>[];
  final levels = {for (final p in pods) depth[p] ?? 0};
  for (final d in (levels.toList()..sort())) {
    final at = [for (final p in pods) if ((depth[p] ?? 0) == d) p];
    final rel = [for (final p in at) if (related.contains(p)) p];
    final left = [...rel];
    while (left.isNotEmpty) {
      // the first pod, in spec order, whose watched pods here are all placed; if they watch each other, the first
      final pick = left.firstWhere((p) => !w.any((e) => e.$1 == p && left.contains(e.$2) && e.$2 != p), orElse: () => left.first);
      left.remove(pick);
      out.add(pick);
    }
    out.addAll([for (final p in at) if (!related.contains(p)) p]);
  }
  return out;
}

/// "q-be5d": a task's chip, from its id's last four characters.
String shortTaskId(String id) => 'q-${id.length <= 4 ? id : id.substring(id.length - 4)}';

class GraphModel {
  GraphModel(this.pods, this.cards, this.wires);

  /// The pods' names, left to right; the last is [youId]'s when the person is asked something.
  final List<String> pods;
  final List<GraphCardData> cards;
  final List<GraphWire> wires;

  Map<String, GraphCardData> get byId => {for (final c in cards) c.id: c};

  List<RouterCard> get routerCards =>
      [for (final c in cards) RouterCard(c.id, c.pod, height: c.id == youId ? 44 : RigGraphRouter.cardH)];

  List<RouterWire> get routerWires =>
      [for (final w in wires) RouterWire(w.id, w.from, w.to, below: w.kind == WireKind.observes, live: w.live)];

  /// Builds the graph from the rig's seats, its topology and its tasks ([queue]: open ones, and the recently done for the past hops).
  static GraphModel build(List<Seat> seats, RigTopology? topology, List<QueueItem> queue) {
    final input = graphInput(seats, topology);
    final seatOf = {for (final s in seats) s.nodeId ?? s.logicalId: s};
    final specPods = <String>[];
    for (final n in input) {
      if (!specPods.contains(n.podId)) specPods.add(n.podId);
    }
    final podOf = {for (final n in input) n.id: n.podId};
    Iterable<(String, String)> podEdges(String kind) => [
          for (final e in topology?.edges ?? const <TopoEdge>[])
            if (e.kind == kind && podOf[e.sourceId] != null && podOf[e.targetId] != null) (podOf[e.sourceId]!, podOf[e.targetId]!)
        ];
    final podNames = flowOrder(specPods, podEdges('delegates_to'), podEdges('can_observe'), podEdges('collaborates_with'));
    final bySession = {
      for (final n in input)
        if (seatOf[n.id]?.sessionName case final s?) s: n.id
    };
    bool open(QueueItem q) => const {'pending', 'in-progress', 'blocked'}.contains(q.state);

    // The task a seat is on: the one it has picked up, else a blocked one, else the newest not yet picked up.
    QueueItem? taskOf(String session) {
      final mine = [for (final q in queue) if (q.destinationSession == session && open(q)) q];
      for (final state in const ['in-progress', 'blocked', 'pending']) {
        final of = mine.where((q) => q.state == state).toList()..sort((a, b) => (b.updated ?? DateTime(0)).compareTo(a.updated ?? DateTime(0)));
        if (of.isNotEmpty) return of.first;
      }
      return null;
    }

    final wires = <String, GraphWire>{};
    void add(String from, String to, WireKind kind, QueueItem? item) {
      final key = '$from>$to:${kind.name}';
      final have = wires[key];
      if (have == null) {
        wires[key] = GraphWire(key, from, to, kind, item: item);
      } else {
        wires[key] = GraphWire(key, from, to, kind, item: have.item, more: have.more + 1);
      }
    }

    final newest = [...queue]..sort((a, b) => (b.updated ?? DateTime(0)).compareTo(a.updated ?? DateTime(0)));
    var asksYou = false;
    for (final q in newest) {
      final from = bySession[q.sourceSession];
      if (from == null) continue;
      if (OpenRigClient.isPerson(q.destinationSession) && open(q)) {
        asksYou = true;
        add(from, youId, WireKind.needsYou, q);
        continue;
      }
      final to = bySession[q.destinationSession];
      if (to == null || to == from) continue;
      final kind = switch (q.state) {
        'in-progress' => WireKind.flight,
        'blocked' => WireKind.blocked,
        'pending' => WireKind.next,
        'done' || 'handed-off' => WireKind.past,
        _ => null,
      };
      if (kind != null) add(from, to, kind, q);
    }
    // A seat that waits on the person with no task naming it still gets its wire.
    for (final n in input) {
      final s = seatOf[n.id];
      if (s != null && s.state == SeatState.needsYou && !wires.values.any((w) => w.from == n.id && w.kind == WireKind.needsYou)) {
        asksYou = true;
        add(n.id, youId, WireKind.needsYou, null);
      }
    }

    // The spec's links, where no task already runs between the two.
    final worked = {for (final w in wires.values) if (w.work) '${w.from}>${w.to}', for (final w in wires.values) if (w.work) '${w.to}>${w.from}'};
    for (final e in topology?.edges ?? const <TopoEdge>[]) {
      if (!seatOf.containsKey(e.sourceId) || !seatOf.containsKey(e.targetId) || e.sourceId == e.targetId) continue;
      final (from, to) = e.kind == 'spawned_by' ? (e.targetId, e.sourceId) : (e.sourceId, e.targetId);
      if (worked.contains('$from>$to')) continue;
      add(from, to, e.kind == 'can_observe' ? WireKind.observes : WireKind.spec, null);
    }

    final pods = [...podNames, if (asksYou) youId];
    final cards = [
      for (final n in input)
        GraphCardData(n.id, n.logicalId, podNames.indexOf(n.podId), seatOf[n.id],
            seatOf[n.id]?.sessionName == null ? null : taskOf(seatOf[n.id]!.sessionName!)),
      if (asksYou) GraphCardData(youId, youId, podNames.length, null, null),
    ];
    return GraphModel(pods, cards, wires.values.toList());
  }
}
