import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/data/needs_you.dart';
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

/// The feed's word that these queue rows wait on the person (the one source the graph reads).
WaitsOnYou _waitsFor(String id) => WaitsOnYou([NeedsYouItem.action(AttentionItem(id: 'queue:$id', kind: 'action', summary: 'x'), null)]);

void main() {
  final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
  final topo = RigTopology.fromJson(conveyorTopology);
  final lead = seats.firstWhere((s) => s.logicalId == 'lead'), impl = seats.firstWhere((s) => s.logicalId == 'impl');
  final review = seats.firstWhere((s) => s.logicalId == 'review'), tests = seats.firstWhere((s) => s.logicalId == 'tests');

  test('every link of the spec is a wire, a task between linked seats rides it, one between others has a line of its own while it is open', () {
    String id(Seat s) => s.nodeId ?? s.logicalId;
    Iterable<GraphWire> between(GraphModel m, Seat a, Seat b) => m.wires.where((w) => {w.from, w.to}.containsAll({id(a), id(b)}));
    final none = GraphModel.build(seats, topo, []);
    final links = none.wires.where((w) => w.to != youId).toList(); // a seat that waits on you has its wire to you too
    expect(links.length, 4, reason: 'the four links of the spec');
    expect(links.every((w) => w.kind == WireKind.spec && w.item == null), isTrue);
    final m = GraphModel.build(seats, topo, [
      item('qitem-1-aaaa', 'in-progress', lead, impl),
      item('qitem-2-bbbb', 'pending', impl, review),
      item('qitem-3-cccc', 'done', review, tests),
      item('qitem-4-dddd', 'blocked', lead, review),
      item('qitem-5-eeee', 'in-progress', lead, tests),
    ]);
    expect(between(m, lead, impl).map((w) => w.kind), [WireKind.flight], reason: 'rides the link, no second line');
    expect(between(m, lead, impl).single.item?.id, 'qitem-1-aaaa');
    expect(between(m, impl, review).single.kind, WireKind.next);
    expect(between(m, lead, review).single.kind, WireKind.blocked);
    expect(between(m, impl, tests).single.kind, WireKind.spec, reason: 'a link with no task stays as drawn');
    expect(between(m, lead, tests).single.kind, WireKind.flight, reason: 'no link: a line for the task');
    expect(between(m, review, tests), isEmpty, reason: 'a closed task on no link leaves no line');
    final closed = GraphModel.build(seats, topo, [item('qitem-6-ffff', 'done', lead, impl)]);
    expect(between(closed, lead, impl).single.kind, WireKind.spec, reason: 'a closed task on a link leaves the link as it was');
    expect(closed.wires.any((w) => w.item != null), isFalse, reason: 'and no chip');
    expect(m.wires.where((w) => w.to != youId).length, 5);
    expect(shortTaskId('qitem-1-aaaa'), 'q-aaaa');
    // Waiting on the person is amber (same rule as the board); on an item or outside, grey.
    final onYou = GraphModel.build(seats, topo, [item('qitem-7-gggg', 'blocked', lead, impl)..waitsOnPerson = true], waits: _waitsFor('qitem-7-gggg'));
    expect(between(onYou, lead, impl).single.kind, WireKind.blockedYou);
    expect(between(GraphModel.build(seats, topo, [item('qitem-7-gggg', 'blocked', lead, impl)..waitsOnPerson = true]), lead, impl).single.kind, WireKind.blocked, reason: 'not in your feed: grey');
    for (final k in [Tokens.light, Tokens.dark]) {
      expect(wireInk(k, WireKind.blockedYou).color, k.wait);
    }
  });

  test('a task against the link\'s direction rides the same wire, marked reversed', () {
    final m = GraphModel.build(seats, topo, [item('qitem-1-aaaa', 'pending', impl, lead)]);
    final w = m.wires.singleWhere((w) => w.item != null);
    expect([w.from, w.to], [lead.nodeId ?? lead.logicalId, impl.nodeId ?? impl.logicalId]);
    expect(w.reverse, isTrue);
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

  testWidgets('a seat box wears its status (working, shell, failed tinted); one that asks you is amber; idle is plain', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final k in [Tokens.light, Tokens.dark]) {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(MaterialApp(
          theme: ThemeData(extensions: [k]),
          home: Scaffold(body: SingleChildScrollView(child: RigGraph(seats: seats, topology: topo, queue: const [], onOpen: (_) {})))));
      final states = {for (final x in seats) x.logicalId: x.state};
      expect(states.values.toSet().containsAll([SeatState.working, SeatState.needsYou, SeatState.idle]), isTrue, reason: 'the fixture has the three');
      for (final x in seats) {
        final card = find.ancestor(of: find.text(x.logicalId), matching: find.byType(GraphSeatCard)).first;
        final box = tester.widget<Container>(find.descendant(of: card, matching: find.byType(Container)).first).decoration! as BoxDecoration;
        final status = Status.of(x.state);
        switch (status) {
          case Status.needsYou:
            expect(box.color, k.waitFill);
            expect((box.border! as Border).top.color, k.waitLine);
          case Status.working || Status.shell || Status.failed:
            final fill = status.wash(k, k.fill, color: status.color(k));
            expect(box.color, fill, reason: '${x.logicalId}: a faded fill of its status colour');
            expect(box.color, isNot(k.fill));
            double ratio(Color a, Color b) {
              final x = a.computeLuminance() + 0.05, y = b.computeLuminance() + 0.05;
              return x > y ? x / y : y / x;
            }
            for (final text in [status.color(k), k.ink, k.muted]) {
              expect(ratio(text, box.color!), greaterThanOrEqualTo(4.5), reason: '${x.logicalId}: text $text on its tint');
            }
            expect((box.border! as Border).top.color, Color.alphaBlend(status.color(k).withValues(alpha: 0.35), fill));
          default:
            expect(box.color, k.fill, reason: '${x.logicalId} is plain');
            expect((box.border! as Border).top.color, k.divider);
        }
      }
    }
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
    expect(find.text('Do qitem-1-aaaa'), findsWidgets);
    expect(find.text('Handed over now'), findsOneWidget);
    await tester.tap(find.text('impl'));
    await tester.pump();
    expect(opened, isNull, reason: 'the first tap selects');
    await tester.tap(find.text('impl'));
    await tester.pump();
    expect(opened?.logicalId, 'impl');
  });

  test('a chip shows the task title, the short id only without one', () {
    final lead = Seat.fromJson(nodes['r-conveyor']!.first);
    expect(taskTitle(item('qitem-1-aaaa', 'pending', lead, lead, summary: ' Fix it ')), 'Fix it');
    expect(taskTitle(item('qitem-1-aaaa', 'pending', lead, lead, summary: '  ')), 'q-aaaa');
  });

  testWidgets('the legend names only the kinds on the graph, in plain words', (tester) async {
    await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Tokens.dark, Brightness.dark),
        home: const Scaffold(body: GraphWireLegend({WireKind.flight, WireKind.next}))));
    expect(find.text('Handed over now'), findsOneWidget);
    expect(find.text('Next step'), findsOneWidget);
    expect(find.text('Watches'), findsNothing);
    expect(find.text('Waiting for you'), findsNothing);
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
    final boxes = {for (final w in m.wires) if (w.item != null) w.id: Rect.fromCenter(center: g.wires[w.id]!.chipAt, width: g.wires[w.id]!.tall ? RigGraphRouter.chipBoxW : RigGraphRouter.chipW, height: g.wires[w.id]!.tall ? RigGraphRouter.chipBoxH : RigGraphRouter.chipH)};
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
    expect(find.byType(PhoneGraph), findsNothing);
    await at(390, false);
    expect(find.byType(PhoneGraph), findsOneWidget);
    expect(find.byType(GraphCanvas), findsOneWidget, reason: 'the same graph widget as the Mac');
    expect(find.byType(RigGraph), findsNothing);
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

  test('every wire is drawn at full strength; pointing at a seat keeps its wires and fades the rest', () {
    expect(wireAlpha(null, false), 1.0);
    expect(wireAlpha('a', true), 1.0);
    expect(wireAlpha('a', false), lessThan(1.0));
  });

  testWidgets('every wire has its chip when nothing is pointed at: a blocked or needs-you task shows', (tester) async {
    await openGraph(tester);
    final g = GraphModel.build(seats, topo, [item('qitem-1-aaaa', 'blocked', lead, impl), item('qitem-2-bbbb', 'pending', impl, 'human@host')],
        waits: _waitsFor('qitem-2-bbbb'));
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: const [Tokens.dark]),
        home: Scaffold(body: SingleChildScrollView(scrollDirection: Axis.horizontal, child: GraphCanvas(model: g, routed: RigGraphRouter.route(g.pods.length, g.routerCards, g.routerWires), onTap: (_) {})))));
    expect(find.byType(WireChip), findsNWidgets(g.wires.where((w) => w.item != null).length));
    expect(g.wires.where((w) => w.item != null).length, greaterThanOrEqualTo(2));
  });

  testWidgets('a wire label takes a second line at the normal text size and keeps to one at a large one, so it never clips', (tester) async {
    final g = GraphModel.build(seats, topo, [item('qitem-1-aaaa', 'blocked', lead, impl)]);
    final wire = g.wires.firstWhere((w) => w.item != null);
    Future<int> lines(double scale) async {
      await tester.pumpWidget(MaterialApp(
          theme: ThemeData(extensions: const [Tokens.dark]),
          builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
          home: Scaffold(body: Center(child: SizedBox(width: 116, height: 32, child: Center(child: WireChip(wire)))))));
      return tester.widget<Text>(find.descendant(of: find.byType(WireChip), matching: find.byType(Text))).maxLines!;
    }
    expect(await lines(1.0), 2);
    expect(await lines(1.3), 1);
  });

  test('the room given spreads the pods and lanes, the cards and gutters never shrink', () {
    final cards = [for (var i = 0; i < 3; i++) RouterCard('c$i', i, height: 92), const RouterCard('d0', 0, height: 92)];
    final wires = [const RouterWire('w', 'c0', 'c1'), const RouterWire('x', 'c1', 'c2')];
    final base = RigGraphRouter.route(3, cards, wires);
    final wide = RigGraphRouter.route(3, cards, wires, fillWidth: 1600, fillHeight: 700);
    expect(base.size.width, lessThan(1600));
    expect(wide.size.width, closeTo(1600, 1));
    expect(wide.size.height, greaterThan(base.size.height));
    expect(wide.size.height, lessThanOrEqualTo(700 + 1));
    expect(wide.cards['c0']!.width, allOf(greaterThan(base.cards['c0']!.width), lessThanOrEqualTo(280)), reason: 'cards widen up to 280');
    expect(wide.cards['c0']!.height, base.cards['c0']!.height);
    expect(wide.pods.first.left, lessThanOrEqualTo(2), reason: 'it starts at the page\'s left edge');
    expect(wide.size.width - wide.pods.last.right, lessThanOrEqualTo(30), reason: 'and ends at the right edge');
    expect(wide.size.height - base.size.height, lessThan(24 * 2 + 1), reason: 'the vertical spread is small');
    final small = RigGraphRouter.route(3, cards, wires, fillWidth: 200, fillHeight: 100);
    expect(small.size, base.size, reason: 'a page smaller than the layout changes nothing');
  });

  group('a new task\'s chip travels its wire once', () {
    Future<void> show(WidgetTester tester, List<QueueItem> q, {bool still = false}) => tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: const [Tokens.dark]),
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: still), child: child!),
        home: Scaffold(body: SingleChildScrollView(child: RigGraph(seats: seats, topology: topo, queue: q, onOpen: (_) {})))));

    void wide(WidgetTester tester) {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    testWidgets('from the sender to where it rests, in 600 ms, and not for what was there when the graph opened', (tester) async {
      wide(tester);
      await show(tester, [item('qitem-1-aaaa', 'pending', lead, impl)]);
      expect(find.byType(WireChip), findsOneWidget);
      final rest = tester.getCenter(find.byType(WireChip));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.getCenter(find.byType(WireChip)), rest, reason: 'a task already there does not travel');
      await show(tester, [item('qitem-1-aaaa', 'pending', lead, impl), item('qitem-2-bbbb', 'pending', lead, review)]);
      expect(find.byType(WireChip), findsNWidgets(2));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.getCenter(find.byWidgetPredicate((w) => w is WireChip && w.wire.item?.id == 'qitem-1-aaaa')), rest, reason: 'the old chip stays');
    });

    testWidgets('it starts at the sender\'s end and rests on the wire after 600 ms', (tester) async {
      wide(tester);
      await show(tester, [item('qitem-1-aaaa', 'pending', lead, impl)]);
      await show(tester, [item('qitem-1-aaaa', 'pending', lead, impl), item('qitem-2-bbbb', 'pending', lead, review)]);
      final chip = find.byWidgetPredicate((w) => w is WireChip && w.wire.item?.id == 'qitem-2-bbbb');
      final start = tester.getCenter(chip);
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pump(const Duration(milliseconds: 300));
      final mid = tester.getCenter(chip);
      await tester.pump(const Duration(milliseconds: 400));
      final rest = tester.getCenter(chip);
      expect(tester.hasRunningAnimations, isFalse);
      expect(start, isNot(rest));
      expect(mid, isNot(start));
      expect(mid, isNot(rest));
      await tester.pump(const Duration(seconds: 2));
      expect(tester.getCenter(chip), rest);
    });

    testWidgets('not with reduce motion', (tester) async {
      wide(tester);
      await show(tester, [item('qitem-1-aaaa', 'pending', lead, impl)], still: true);
      await show(tester, [item('qitem-1-aaaa', 'pending', lead, impl), item('qitem-2-bbbb', 'pending', lead, review)], still: true);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('not while the window is inactive; a task handed to another seat travels again', (tester) async {
      wide(tester);
      addTearDown(() => windowActive.value = true);
      await show(tester, [item('qitem-1-aaaa', 'pending', lead, impl)]);
      windowActive.value = false;
      await show(tester, [item('qitem-1-aaaa', 'pending', lead, impl), item('qitem-2-bbbb', 'pending', lead, review)]);
      expect(tester.hasRunningAnimations, isFalse);
      windowActive.value = true;
      await show(tester, [item('qitem-1-aaaa', 'pending', lead, review), item('qitem-2-bbbb', 'pending', lead, review)]);
      expect(tester.hasRunningAnimations, isTrue, reason: 'qitem-1 is with another seat now');
      await tester.pump(const Duration(seconds: 1));
    });
  });

  test('a waiting (blocked) wire is grey like the board, and never the failed red', () {
    for (final k in [Tokens.light, Tokens.dark]) {
      expect(wireInk(k, WireKind.blocked).color, Status.idle.color(k));
      expect(wireInk(k, WireKind.blocked).color, isNot(Status.failed.color(k)));
    }
  });

  testWidgets('tapping a task chip opens that task; the chip is a button with a label', (tester) async {
    final g = GraphModel.build(seats, topo, [item('qitem-1-aaaa', 'blocked', lead, impl)]);
    QueueItem? opened;
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: const [Tokens.dark]),
        home: Scaffold(
            body: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: GraphCanvas(model: g, routed: RigGraphRouter.route(g.pods.length, g.routerCards, g.routerWires), onTap: (_) {}, onTask: (q) => opened = q)))));
    expect(find.bySemanticsLabel(RegExp('Open task .*waiting')), findsOneWidget);
    await tester.tap(find.byType(WireChip).first);
    expect(opened?.id, 'qitem-1-aaaa');
    handle.dispose();
  });

  test('the you card is a small pill: its column is narrower, and a filled page still ends at its right edge', () {
    RouterCard c(int i, {double? width}) => RouterCard('c$i', i, width: width);
    List<RouterWire> w = const [RouterWire('a', 'c0', 'c1'), RouterWire('b', 'c1', 'c2')];
    final plain = RigGraphRouter.route(3, [c(0), c(1), c(2)], w);
    final pill = RigGraphRouter.route(3, [c(0), c(1), c(2, width: 96)], w);
    expect(plain.size.width - pill.size.width, closeTo(RigGraphRouter.cardW - 96, 0.1));
    expect(pill.cards['c2']!.width, 96);
    final fill = RigGraphRouter.route(3, [c(0), c(1), c(2, width: 96)], w, fillWidth: 1200);
    expect(fill.size.width, closeTo(1200, 1));
    expect(fill.cards['c2']!.width, 96);
    expect(fill.cards['c2']!.right, lessThanOrEqualTo(fill.size.width));
  });

  testWidgets('a page narrower than the graph still shows all of it, the you card whole, down to the 0.6 floor', (tester) async {
    tester.view.physicalSize = const Size(560, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        home: Scaffold(body: Padding(padding: const EdgeInsets.all(20), child: RigGraph(seats: seats, topology: topo, queue: const [], onOpen: (_) {})))));
    final r = tester.getRect(find.byType(YouCard));
    expect(r.right, lessThanOrEqualTo(540), reason: 'inside the page, not past its edge');
    expect(r.width, greaterThanOrEqualTo(96 * 0.6 - 1));
  });

  testWidgets('the drawing and the legend under it are centred in the height given, 24 px under the top at the least, and stay so after a resize', (tester) async {
    Future<void> check(double h) async {
      tester.view.physicalSize = const Size(1400, 1400);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(MaterialApp(
          theme: buildTheme(Tokens.light, Brightness.light),
          home: Scaffold(body: SingleChildScrollView(child: RigGraph(seats: seats, topology: topo, queue: const [], onOpen: (_) {}, height: h)))));
      final top = tester.getRect(find.byType(GraphCanvas)).top - tester.getTopLeft(find.byType(RigGraph)).dy;
      final below = tester.getRect(find.byType(RigGraph)).bottom - tester.getRect(find.byType(GraphWireLegend)).bottom;
      expect(top, greaterThanOrEqualTo(24));
      if (tester.getSize(find.byType(RigGraph)).height > h + 0.5) return; // taller than the room: it scrolls
      expect(top - 24, closeTo(below, 1), reason: 'equal space above the drawing and under the legend in $h');
    }

    addTearDown(tester.view.reset);
    await check(900);
    await check(700);
    await check(300);
  });

  test('dashes sit at the canvas\'s own positions: a line drawn either way, from anywhere, has the same dashes', () {
    Set<double> starts(Path p) => {for (final d in GraphPainter.dashes(p, 2, 3)) (d.getBounds().left * 2).round() / 2};
    final right = starts(Path()..moveTo(10, 5)..lineTo(110, 5)), left = starts(Path()..moveTo(97, 5)..lineTo(33, 5));
    // every dash that starts in the part both cover is a dash of the other, at a multiple of the period (5)
    for (final x in right.where((x) => x > 35 && x < 95)) {
      expect(x % 5, 0);
      expect(left.contains(x), isTrue, reason: 'dash at $x');
    }
  });

  test('dotted pieces two wires share are the same pieces (so the painter draws them once)', () {
    Set<List<double>> pieces(Path p) => {for (final d in GraphPainter.dashes(p, 2, 3)) [for (final v in [d.getBounds().top, d.getBounds().bottom]) (v * 2).roundToDouble() / 2]};
    final a = pieces(Path()..moveTo(100, 20)..lineTo(100, 200)), b = pieces(Path()..moveTo(100, 150)..lineTo(100, 31));
    final mine = b.where((r) => r[0] > 36 && r[1] < 145).toList();
    expect(mine, isNotEmpty);
    expect(mine.every((r) => a.any((x) => x[0] == r[0] && x[1] == r[1])), isTrue);
  });

  test('no chip sits on a pod\'s border', () {
    final m = GraphModel.build(seats, topo, [item('qitem-1-aaaa', 'in-progress', lead, impl), item('qitem-2-bbbb', 'pending', impl, review), item('qitem-4-dddd', 'blocked', lead, review)]);
    final g = RigGraphRouter.route(m.pods.length, m.routerCards, m.routerWires, fillWidth: 1200, fillHeight: 400);
    for (final w in g.wires.values) {
      final box = Rect.fromCenter(center: w.chipAt, width: RigGraphRouter.chipW, height: RigGraphRouter.chipH);
      for (final pod in g.pods) {
        final inner = pod.deflate(2), outer = pod.inflate(2);
        expect(!box.overlaps(outer) || (inner.contains(box.topLeft) && inner.contains(box.bottomRight)), isTrue, reason: '${w.id} chip $box pod $pod pts ${w.points}');
      }
    }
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
    final working = find.textContaining('Working', findRichText: true);
    expect(working, findsWidgets);
    for (final w in working.evaluate().where((w) => w.widget is Text && (w.widget as Text).textSpan != null)) {
      expect(((w.widget as Text).textSpan! as TextSpan).children!.first.style!.color, Status.working.color(k), reason: 'Working is the working green');
    }
  });

  testWidgets('a seat on a shell reads Shell in shell blue, not Working', (tester) async {
    final shellSeat = (Seat.fromJson({...nodes['r-conveyor']!.firstWhere((n) => n['logicalId'] == 'impl'), 'activityState': {'activity': 'idle-at-prompt', 'needsInput': {'count': 0}}})..waitingSubagents = 1);
    final c = GraphCardData(shellSeat.logicalId, shellSeat.logicalId, 0, shellSeat, null);
    await tester.pumpWidget(MaterialApp(theme: ThemeData(extensions: const [Tokens.dark]), home: Scaffold(body: GraphSeatCard(c, selected: false, onTap: () {}))));
    expect(shellSeat.state, SeatState.shell);
    final t = tester.widget<RichText>(find.textContaining('Shell', findRichText: true));
    final spans = <TextSpan>[];
    (t.text as TextSpan).visitChildren((s) {
      if (s is TextSpan && (s.text ?? '').contains('Shell')) spans.add(s);
      return true;
    });
    expect(spans.single.style!.color, Status.shell.color(Tokens.dark));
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

  test('no two wires lie on one horizontal run unless they leave the same card, faded ones included (the conveyor rig, a task on each link)', () {
    final m = GraphModel.build(seats, topo, [
      item('qitem-1-aaaa', 'in-progress', lead, impl),
      item('qitem-2-bbbb', 'pending', impl, review),
      item('qitem-3-cccc', 'blocked', lead, review),
      item('qitem-4-dddd', 'done', review, tests),
      item('qitem-5-eeee', 'pending', tests, 'human@host'),
    ]);
    final g = RigGraphRouter.route(m.pods.length, m.routerCards, m.routerWires);
    final ws = m.wires.where((w) => g.wires[w.id] != null).toList();
    for (var i = 0; i < ws.length; i++) {
      for (var j = i + 1; j < ws.length; j++) {
        if (ws[i].from == ws[j].from) continue; // wires from one card share their first lane
        final a = g.wires[ws[i].id]!.points, b = g.wires[ws[j].id]!.points;
        for (var x = 0; x < a.length - 1; x++) {
          for (var y = 0; y < b.length - 1; y++) {
            if (a[x].dy != a[x + 1].dy || b[y].dy != b[y + 1].dy || a[x].dy != b[y].dy) continue;
            final lo = [a[x].dx < a[x + 1].dx ? a[x].dx : a[x + 1].dx, b[y].dx < b[y + 1].dx ? b[y].dx : b[y + 1].dx].reduce((p, q) => p > q ? p : q);
            final hi = [a[x].dx > a[x + 1].dx ? a[x].dx : a[x + 1].dx, b[y].dx > b[y + 1].dx ? b[y].dx : b[y + 1].dx].reduce((p, q) => p < q ? p : q);
            expect(hi - lo, lessThanOrEqualTo(0.5), reason: '${ws[i].id} and ${ws[j].id} share a run at y ${a[x].dy}');
          }
        }
      }
    }
  });

  Future<String> cardLine(WidgetTester tester, Seat seat, double width) async {
    final c = GraphCardData(seat.logicalId, seat.logicalId, 0, seat, null);
    await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Tokens.dark, Brightness.dark),
        home: Scaffold(body: Center(child: SizedBox(width: width, child: GraphSeatCard(c, selected: false, onTap: () {}))))));
    final line = find.descendant(of: find.byType(GraphSeatCard), matching: find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().startsWith(RegExp('Working|Needs you|Idle'))));
    final p = tester.renderObject<RenderParagraph>(line);
    expect(p.didExceedMaxLines, isFalse, reason: 'never cut mid-word: ${p.text.toPlainText()}');
    return p.text.toPlainText();
  }

  testWidgets('a graph card line is whole or not there: state, model, then the age only when it fits', (tester) async {
    final lead = Seat.fromJson(nodes['r-team']!.first);
    expect(lead.state, SeatState.working);
    expect(await cardLine(tester, lead, 172), 'Working  Opus 5.5 · 2m', reason: 'the narrowest card holds all of it');
    expect(await cardLine(tester, lead, 122), 'Working  Opus 5.5', reason: 'the age does not fit whole: no dot, no age');
    final review = Seat.fromJson({...nodes['r-conveyor']!.firstWhere((n) => n['logicalId'] == 'review')});
    expect(review.state, SeatState.needsYou);
    expect(await cardLine(tester, review, 142), 'Needs you  Sonnet 5.5', reason: 'the model whole, the age gone');
    expect(await cardLine(tester, review, 90), 'Needs you', reason: 'no room for the model: the state alone, no dangling piece');
  });

  testWidgets('dots run along the live wires; they stand still under Reduce Motion and while the tab is hidden', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    animateStatusSpinners = true;
    addTearDown(() => animateStatusSpinners = false);
    final queue = [
      QueueItem(id: 'qitem-1-aaaa', summary: 'Do it', state: 'in-progress', sourceSession: seats.first.sessionName, destinationSession: seats[1].sessionName, updated: DateTime.utc(2026, 12, 15, 9))
    ];
    Future<void> pump({bool reduce = false, bool shown = true}) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(MaterialApp(
          theme: ThemeData(extensions: const [Tokens.dark]),
          home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduce),
              child: TickerMode(enabled: shown, child: Scaffold(body: SingleChildScrollView(child: RigGraph(seats: seats, topology: topo, queue: queue, onOpen: (_) {}))))))); 
      await tester.pump(const Duration(milliseconds: 50));
    }
    await pump();
    expect(find.byType(WireDots), findsOneWidget);
    expect(tester.binding.transientCallbackCount, greaterThan(0), reason: 'the dots run');
    await pump(reduce: true);
    expect(tester.binding.transientCallbackCount, 0, reason: 'Reduce Motion: still');
    await pump(shown: false);
    expect(tester.binding.transientCallbackCount, 0, reason: 'hidden tab: no ticker');
    // Nothing in flight and nobody asking: nothing to run along, so no ticker keeps the canvas drawing.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: const [Tokens.dark]),
        home: Scaffold(
            body: SingleChildScrollView(
                child: RigGraph(seats: [for (final s in seats) if (s.state != SeatState.needsYou) s], topology: topo, queue: const [], onOpen: (_) {})))));
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.binding.transientCallbackCount, 0, reason: 'no live wire: the dots do not tick');
    await tester.pumpWidget(const SizedBox());
  });
}
