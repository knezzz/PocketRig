import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/rig/graph_model.dart';
import 'package:pocket_rig/ui/rig/graph_router.dart';
import 'package:pocket_rig/ui/rig/rig_graph.dart';
import 'package:pocket_rig/ui/rig/rig_graph_live.dart';
import 'package:pocket_rig/ui/rig/rig_graph_phone.dart';
import 'package:pocket_rig/ui/status_shape.dart' show Status;
import 'package:pocket_rig/ui/theme.dart';

import 'golden/fixtures.dart';

QueueItem item(String id, String state, Seat from, Object to, {String? summary}) => QueueItem(
    id: id,
    summary: summary ?? 'Do $id',
    state: state,
    sourceSession: from.sessionName,
    destinationSession: to is Seat ? to.sessionName : '$to',
    updated: DateTime.utc(2026, 12, 15, 9));

void main() {
  final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
  final topo = RigTopology.fromJson(conveyorTopology);
  final lead = seats.firstWhere((s) => s.logicalId == 'lead'), impl = seats.firstWhere((s) => s.logicalId == 'impl');
  final review = seats.firstWhere((s) => s.logicalId == 'review'), tests = seats.firstWhere((s) => s.logicalId == 'tests');

  test('a task between two seats is a wire of its state, newest chip, and hides the spec link on that pair', () {
    final m = GraphModel.build(seats, topo, [
      item('qitem-1-aaaa', 'in-progress', lead, impl),
      item('qitem-2-bbbb', 'pending', impl, review),
      item('qitem-3-cccc', 'done', review, tests),
      item('qitem-4-dddd', 'blocked', lead, review),
    ]);
    WireKind? kind(Seat a, Seat b) => m.wires.where((w) => w.from == (a.nodeId ?? a.logicalId) && w.to == (b.nodeId ?? b.logicalId) && w.work).firstOrNull?.kind;
    expect(kind(lead, impl), WireKind.flight);
    expect(kind(impl, review), WireKind.next);
    expect(kind(review, tests), WireKind.past);
    expect(kind(lead, review), WireKind.blocked);
    expect(m.wires.where((w) => w.kind == WireKind.spec && w.from == (lead.nodeId ?? lead.logicalId) && w.to == (impl.nodeId ?? impl.logicalId)), isEmpty,
        reason: 'a task already runs on that pair');
    expect(shortTaskId('qitem-1-aaaa'), 'q-aaaa');
  });

  test('a seat\'s card shows the task it picked up first, else a blocked one, else the newest waiting', () {
    final m = GraphModel.build(seats, topo, [
      item('qitem-1-aaaa', 'pending', lead, impl),
      item('qitem-2-bbbb', 'blocked', lead, impl),
      item('qitem-3-cccc', 'in-progress', review, impl),
    ]);
    expect(m.cards.firstWhere((c) => c.logicalId == 'impl').task?.id, 'qitem-3-cccc');
    expect(m.cards.firstWhere((c) => c.logicalId == 'tests').task, isNull);
  });

  test('a task to a person, and a seat that asks, put a you card at the end with a needs-you wire', () {
    final m = GraphModel.build(seats, topo, [item('qitem-9-zzzz', 'pending', impl, 'human-person@kernel')]);
    expect(m.pods.last, youId);
    expect(m.wires.where((w) => w.kind == WireKind.needsYou && w.to == youId).length, greaterThanOrEqualTo(1));
    expect(GraphModel.build([for (final s in seats) if (s.state != SeatState.needsYou) s], topo, const []).pods.contains(youId), isFalse);
  });

  testWidgets('cards, chips and the legend draw; a tap selects, a tap on the selected seat opens it', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Seat? opened;
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: const [Tokens.dark]),
        home: Scaffold(
            body: SingleChildScrollView(
                child: RigGraph(seats: seats, topology: topo, queue: [item('qitem-1-aaaa', 'in-progress', lead, impl)], onOpen: (s) => opened = s)))));
    expect(find.text('lead'), findsOneWidget);
    expect(find.text('q-aaaa'), findsWidgets);
    expect(find.text('next hop'), findsOneWidget);
    expect(find.textContaining('observes'), findsOneWidget);
    await tester.tap(find.text('impl'));
    await tester.pump();
    expect(opened, isNull, reason: 'the first tap selects');
    await tester.tap(find.text('impl'));
    await tester.pump();
    expect(opened?.logicalId, 'impl');
  });

  test('a can_observe edge is an observes wire (the daemon\'s kind name), the other spec kinds are spec wires', () {
    final t = RigTopology.fromJson({
      'rig': {'id': 'r-conveyor', 'name': 'conveyor'},
      'nodes': [for (final n in nodes['r-conveyor']!) {'id': n['nodeId'], 'logicalId': n['logicalId'], 'podId': n['podId']}],
      'edges': [
        {'sourceId': 'n-conveyor-lead', 'targetId': 'n-conveyor-impl', 'kind': 'can_observe'},
        {'sourceId': 'n-conveyor-lead', 'targetId': 'n-conveyor-review', 'kind': 'delegates_to'},
      ],
    });
    final m = GraphModel.build(seats, t, const []);
    expect(m.wires.where((w) => w.kind == WireKind.observes), hasLength(1));
    expect(m.wires.where((w) => w.kind == WireKind.spec), hasLength(1));
  });

  test('a chip sits on its own wire and covers no other wire or card (the conveyor rig with a task on each link)', () {
    final m = GraphModel.build(seats, topo, [
      item('qitem-1-aaaa', 'in-progress', lead, impl),
      item('qitem-2-bbbb', 'pending', impl, review),
      item('qitem-3-cccc', 'done', review, tests),
      item('qitem-4-dddd', 'blocked', lead, review),
      item('qitem-5-eeee', 'pending', tests, 'human@host'),
    ]);
    final g = RigGraphRouter.route(m.pods.length, m.routerCards, m.routerWires);
    final boxes = {for (final w in m.wires) if (w.item != null) w.id: Rect.fromCenter(center: g.wires[w.id]!.chipAt, width: RigGraphRouter.chipW, height: RigGraphRouter.chipH)};
    for (final e in boxes.entries) {
      for (final o in g.wires.values) {
        // the wires drawn without a seat pointed at; the others show for one seat only, under the chip
        if (o.id == e.key || !m.wires.firstWhere((w) => w.id == o.id).live) continue;
        for (var i = 0; i < o.points.length - 1; i++) {
          // On its own line (wires into one card share their last run) is the same line.
          if (o.points[i].dy == o.points[i + 1].dy && o.points[i].dy == e.value.center.dy) continue;
          expect(Rect.fromPoints(o.points[i], o.points[i + 1]).inflate(1.5).overlaps(e.value), isFalse, reason: '${e.key} over ${o.id}');
        }
      }
      for (final c in g.cards.values) {
        expect(c.overlaps(e.value), isFalse, reason: '${e.key} over a card');
      }
    }
  });

  testWidgets('on the Mac the graph is always the wide one, fitted to a narrow page; the phone has the List | Graph', (tester) async {
    Future<void> at(double w, bool desktop) async {
      isDesktop = desktop;
      tester.view.physicalSize = Size(w, 900);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(MaterialApp(
          theme: ThemeData(extensions: const [Tokens.dark]),
          home: Scaffold(body: SingleChildScrollView(child: RigGraphLive(rig: rigFromFixture('r-conveyor'), seats: seats, topology: topo, queue: const [], onOpen: (_) {})))));
      await tester.pump();
    }

    addTearDown(() {
      isDesktop = false;
      tester.view.reset();
    });
    await at(700, true);
    expect(find.byType(RigGraph), findsOneWidget);
    expect(find.byType(RigGraphPhone), findsNothing);
    await at(390, false);
    expect(find.byType(RigGraphPhone), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  Future<void> openGraph(WidgetTester tester, {bool reduce = false}) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: const [Tokens.dark]),
        home: MediaQuery(
            data: MediaQueryData(size: const Size(1400, 900), disableAnimations: reduce),
            child: Scaffold(
                body: SingleChildScrollView(
                    child: RigGraph(seats: seats, topology: topo, queue: [item('qitem-1-aaaa', 'in-progress', lead, impl)], onOpen: (_) {}))))));
  }

  testWidgets('only live wires are drawn until a seat is pointed at, and then that seat\'s too', (tester) async {
    await openGraph(tester);
    final g = GraphModel.build(seats, topo, [item('qitem-1-aaaa', 'in-progress', lead, impl)]);
    expect(g.wires.where((w) => w.live).map((w) => w.kind), contains(WireKind.flight));
    expect(g.wires.where((w) => !w.live).every((w) => !w.shownFor(null)), isTrue);
    final spec = g.wires.firstWhere((w) => w.kind == WireKind.spec);
    expect(spec.shownFor(null), isFalse);
    expect(spec.shownFor(spec.from), isTrue);
    expect(spec.shownFor(spec.to), isTrue);
    expect(spec.shownFor('someone-else'), isFalse);
  });

  test('pods are in the order work flows, ties and cycles in the spec\'s order', () {
    expect(flowOrder(['design', 'dev', 'product', 'quality'], [('product', 'dev'), ('dev', 'quality'), ('quality', 'design')]), ['product', 'dev', 'quality', 'design']);
    expect(flowOrder(['b', 'a', 'c'], const []), ['b', 'a', 'c']);
    expect(flowOrder(['a', 'b'], [('a', 'b'), ('b', 'a')]), ['a', 'b']);
  });

  test('the real design-fix rig: product, dev, quality, design; the order ignores the tasks', () {
    final order = flowOrder(['product', 'design', 'dev', 'quality'], [('product', 'design'), ('product', 'dev'), ('product', 'quality')],
        [('quality', 'dev'), ('quality', 'dev')], [('dev', 'dev')]);
    expect(order, ['product', 'dev', 'quality', 'design']);
  });

  test('a chip sits on a horizontal run of its wire, never on a vertical one', () {
    final g = RigGraphRouter.route(3, [
      const RouterCard('a', 0, height: 92),
      const RouterCard('b', 1, height: 92),
      const RouterCard('c', 1, height: 92),
      const RouterCard('d', 2, height: 92),
    ], [
      const RouterWire('w0', 'a', 'c'),
      const RouterWire('w1', 'a', 'd'),
      const RouterWire('w2', 'b', 'd'),
    ]);
    for (final w in g.wires.values) {
      var onHorizontal = false;
      for (var i = 0; i < w.points.length - 1; i++) {
        final p = w.points[i], q = w.points[i + 1];
        if (p.dy == q.dy && w.chipAt.dy == p.dy && w.chipAt.dx >= (p.dx < q.dx ? p.dx : q.dx) - 0.01 && w.chipAt.dx <= (p.dx > q.dx ? p.dx : q.dx) + 0.01) onHorizontal = true;
      }
      expect(onHorizontal, isTrue, reason: 'chip at ${w.chipAt} on ${w.points}');
    }
  });

  test('parallel runs in the corridor above the pods are at least 6 px apart', () {
    final g = RigGraphRouter.route(4, [
      const RouterCard('a0', 0, height: 92),
      const RouterCard('a1', 0, height: 92),
      const RouterCard('b', 1, height: 92),
      const RouterCard('c', 2, height: 92),
      const RouterCard('d', 3, height: 92),
    ], [
      const RouterWire('w0', 'a0', 'd'),
      const RouterWire('w1', 'a1', 'd'),
      const RouterWire('w2', 'b', 'd'),
    ]);
    final ys = [for (final w in g.wires.values) w.points.map((p) => p.dy).reduce((a, b) => a < b ? a : b)]..sort();
    expect(ys.toSet().length, 3);
    for (var i = 1; i < ys.length; i++) {
      expect(ys[i] - ys[i - 1], greaterThanOrEqualTo(6));
    }
  });

  testWidgets('Working reads in the working green, as on the Agents tab, not blue', (tester) async {
    await openGraph(tester);
    const k = Tokens.dark;
    final working = find.textContaining('Working');
    expect(working, findsWidgets);
    for (final w in working.evaluate()) {
      expect((w.widget as Text).style!.color, Status.working.textColor(k), reason: 'Working is the working green');
    }
  });

  testWidgets('a seat on a shell reads Shell in shell blue, not Working', (tester) async {
    final shellSeat = (Seat.fromJson({...nodes['r-conveyor']!.firstWhere((n) => n['logicalId'] == 'impl'), 'activityState': {'activity': 'idle-at-prompt', 'needsInput': {'count': 0}}})..waitingSubagents = 1);
    final c = GraphCardData(shellSeat.logicalId, shellSeat.logicalId, 0, shellSeat, null);
    await tester.pumpWidget(MaterialApp(theme: ThemeData(extensions: const [Tokens.dark]), home: Scaffold(body: GraphSeatCard(c, selected: false, onTap: () {}))));
    expect(shellSeat.state, SeatState.shell);
    final t = tester.widget<Text>(find.textContaining('Shell'));
    expect(t.style!.color, Status.shell.textColor(Tokens.dark));
    expect(find.textContaining('Working'), findsNothing);
  });

  test('two wires between one pair of cards each have their own lane, rows and chip', () {
    for (final (podA, podB) in [(0, 1), (0, 2), (1, 1)]) {
      final g = RigGraphRouter.route(3, [
        RouterCard('a', podA, height: 92),
        RouterCard('b', podB, height: 92, ),
        if (podA == podB) const RouterCard('x', 0, height: 92),
        const RouterCard('m', 1, height: 92),
      ], [
        const RouterWire('blocked', 'a', 'b'),
        const RouterWire('next', 'a', 'b'),
      ]);
      final one = g.wires['blocked']!, two = g.wires['next']!;
      final segs = [
        for (final w in [one, two]) [for (var i = 0; i < w.points.length - 1; i++) (w.points[i], w.points[i + 1])]
      ];
      // no segment of one lies on a segment of the other
      for (final a in segs[0]) {
        for (final b in segs[1]) {
          final sameLine = (a.$1.dx == a.$2.dx && b.$1.dx == b.$2.dx && a.$1.dx == b.$1.dx) || (a.$1.dy == a.$2.dy && b.$1.dy == b.$2.dy && a.$1.dy == b.$1.dy);
          final overlap = Rect.fromPoints(a.$1, a.$2).intersect(Rect.fromPoints(b.$1, b.$2));
          expect(sameLine && overlap.width >= 0 && overlap.height >= 0, isFalse, reason: 'pods $podA>$podB: $a lies on $b');
        }
      }
      final c1 = Rect.fromCenter(center: one.chipAt, width: RigGraphRouter.chipW, height: RigGraphRouter.chipH);
      final c2 = Rect.fromCenter(center: two.chipAt, width: RigGraphRouter.chipW, height: RigGraphRouter.chipH);
      expect(c1.overlaps(c2), isFalse, reason: 'both chips show');
    }
  });
}
