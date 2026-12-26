import '../../api/openrig_client.dart' show OpenRigClient;
import '../../data/needs_you.dart' show WaitsOnYou;
import '../../models.dart';
import '../status_shape.dart' show Status;
import 'graph_router.dart';
import 'queue_board.dart' show rowStatus;
import 'seat_graph.dart' show graphInput;

/// What a wire of the rig graph says. In flight and blocked are tasks being worked; next hop is one not yet picked up;/// that has been done; needs you is a seat asking the person; spec is a link in the rig's spec (delegates to); observes is the
/// spec's watching link.
/// [blocked] is waiting (on an item or an outside wait); [blockedYou] waits on the person (amber).
enum WireKind { flight, blocked, blockedYou, needsYou, next, spec, observes }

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
  GraphWire(this.id, this.from, this.to, this.kind, {this.item, this.more = 0, this.watch = false, this.reverse = false});
  final String id;
  final String from;
  final String to;
  final WireKind kind;

  /// The newest task on it (its chip), and how many more share the wire.
  final QueueItem? item;
  final int more;

  bool get work => kind != WireKind.spec && kind != WireKind.observes;

  /// What is happening now (in flight, blocked, next hop, needs you); drawn over the rest, which is spec and observes.
  bool get live => kind == WireKind.flight || kind == WireKind.blocked || kind == WireKind.blockedYou || kind == WireKind.needsYou || kind == WireKind.next;

  /// A spec link that watches (can_observe), whatever task rides it: routed under the pods.
  final bool watch;

  /// The task on it goes from [to] to [from] (a task against the link's direction).
  final bool reverse;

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
/// A task's title for a chip (its summary), the short id when it has none.
String taskTitle(QueueItem q) => q.summary.trim().isEmpty ? shortTaskId(q.id) : q.summary.trim();

String shortTaskId(String id) => 'q-${id.length <= 4 ? id : id.substring(id.length - 4)}';

class GraphModel {
  GraphModel(this.pods, this.cards, this.wires);

  /// The pods' names, left to right; the last is [youId]'s when the person is asked something.
  final List<String> pods;
  final List<GraphCardData> cards;
  final List<GraphWire> wires;

  Map<String, GraphCardData> get byId => {for (final c in cards) c.id: c};

  List<RouterCard> get routerCards =>
      [for (final c in cards) RouterCard(c.id, c.pod, height: c.id == youId ? 44 : RigGraphRouter.cardH, width: c.id == youId ? 96 : null)];

  List<RouterWire> get routerWires =>
      [for (final w in wires) RouterWire(w.id, w.from, w.to, below: w.watch || w.kind == WireKind.observes)];

  /// Builds the graph from the rig's seats, its topology and its tasks ([queue]: its open ones; a closed task leaves no line).
  static GraphModel build(List<Seat> seats, RigTopology? topology, List<QueueItem> queue, {WaitsOnYou? waits}) {
    // The one source of what waits on the person; with no feed, only what the seats themselves say.
    final w = waits ?? WaitsOnYou.ofSeats(seats);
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

    // Every link of the spec is a wire, always. A task between two seats that share a link rides that wire; one between seats with no
    // link gets a line of its own, for as long as the task is open.
    final links = <String, (String, String, bool)>{}; // a link's wire key -> (from, to, watches)
    final linkOf = <String, String>{}; // a pair of seats (either way) -> the first link's key
    for (final e in topology?.edges ?? const <TopoEdge>[]) {
      if (!seatOf.containsKey(e.sourceId) || !seatOf.containsKey(e.targetId) || e.sourceId == e.targetId) continue;
      final (from, to) = e.kind == 'spawned_by' ? (e.targetId, e.sourceId) : (e.sourceId, e.targetId);
      final watch = e.kind == 'can_observe';
      final key = '$from>$to:${watch ? WireKind.observes.name : WireKind.spec.name}';
      links[key] = (from, to, watch);
      linkOf.putIfAbsent('$from>$to', () => key);
      linkOf.putIfAbsent('$to>$from', () => key);
    }
    const rank = [WireKind.blockedYou, WireKind.blocked, WireKind.flight, WireKind.next];
    final rides = <String, List<(WireKind, QueueItem, bool)>>{};

    final newest = [...queue]..sort((a, b) => (b.updated ?? DateTime(0)).compareTo(a.updated ?? DateTime(0)));
    var asksYou = false;
    for (final q in newest) {
      final from = bySession[q.sourceSession];
      if (from == null) continue;
      if (OpenRigClient.isPerson(q.destinationSession) && open(q) && w.ask(q)) {
        asksYou = true;
        add(from, youId, WireKind.needsYou, q);
        continue;
      }
      final to = bySession[q.destinationSession];
      if (to == null || to == from) continue;
      final kind = switch (q.state) {
        'in-progress' => WireKind.flight,
        'blocked' => rowStatus(q, w.askIds) == Status.needsYou ? WireKind.blockedYou : WireKind.blocked,
        'pending' => WireKind.next,
        _ => null,
      };
      if (kind == null) continue; // a closed task leaves no line and no chip
      final link = linkOf['$from>$to'];
      if (link != null) {
        (rides[link] ??= []).add((kind, q, links[link]!.$1 != from));
      } else {
        add(from, to, kind, q);
      }
    }
    for (final MapEntry(key: key, value: (from, to, watch)) in links.entries) {
      final on = rides[key];
      if (on == null) {
        wires[key] = GraphWire(key, from, to, watch ? WireKind.observes : WireKind.spec, watch: watch);
        continue;
      }
      final kind = rank.firstWhere((k) => on.any((r) => r.$1 == k));
      final same = on.where((r) => r.$1 == kind).toList();
      wires[key] = GraphWire(key, from, to, kind, item: same.first.$2, more: same.length - 1, watch: watch, reverse: same.first.$3);
    }
    // A seat that waits on the person with no task naming it still gets its wire.
    for (final n in input) {
      final s = seatOf[n.id];
      if (s != null && (w.seat(s) || s.state == SeatState.needsYou && waits == null) && !wires.values.any((w) => w.from == n.id && w.kind == WireKind.needsYou)) {
        asksYou = true;
        add(n.id, youId, WireKind.needsYou, null);
      }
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
