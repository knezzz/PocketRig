import 'dart:math' show min;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/rig/graph_model.dart';
import 'package:pocket_rig/ui/rig/graph_router.dart';
import 'package:pocket_rig/ui/rig/rig_graph_phone.dart';
import 'package:pocket_rig/ui/theme.dart';

import 'package:pocket_rig/ui/rig/rig_graph.dart' show WireChip;
import 'package:pocket_rig/ui/rig/graph_hint.dart' show forgetGraphHint;
import 'golden/fixtures.dart';

double mapOpacity(WidgetTester tester) =>
    tester.widget<AnimatedOpacity>(find.ancestor(of: find.byType(GraphMinimap), matching: find.byType(AnimatedOpacity))).opacity;

void main() {
  setUp(forgetGraphHint);
  testWidgets('phone: List by default with each seat\'s wires; Graph shows the minimap; a tap selects and the panel opens the agent', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
    final lead = seats.firstWhere((s) => s.logicalId == 'lead'), impl = seats.firstWhere((s) => s.logicalId == 'impl');
    final queue = [
      QueueItem(id: 'qitem-1-aaaa', summary: 'Do it', state: 'in-progress', sourceSession: lead.sessionName, destinationSession: impl.sessionName, updated: DateTime.utc(2026, 12, 15, 9))
    ];
    Seat? opened;
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: const [Tokens.dark]),
        home: Scaffold(
            body: SingleChildScrollView(
                child: RigGraphPhone(seats: seats, topology: RigTopology.fromJson(conveyorTopology), queue: queue, onOpen: (s) => opened = s)))));
    expect(find.textContaining('in flight'), findsWidgets, reason: 'the list shows the wire under the seat');
    expect(find.byType(GraphMinimap), findsNothing);
    await tester.tap(find.text('Graph'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(mapOpacity(tester), 0, reason: 'the minimap shows only while the graph is dragged');
    expect(find.text('Open agent'), findsNothing);
    final m = tester.widget<InteractiveViewer>(find.byType(InteractiveViewer)).transformationController!.value;
    expect(m.getMaxScaleOnAxis(), 1.0, reason: 'opens at a readable size, not fit-all');
    expect(find.textContaining('Tap a seat'), findsOneWidget);
    await tester.tap(find.text('lead').first);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Open agent'), findsOneWidget);
    await tester.tap(find.text('Open agent'));
    expect(opened?.logicalId, 'lead', reason: 'the pod that needs you is the one in view');
    expect(find.textContaining('Tap a seat'), findsNothing, reason: 'the hint shows once');
    await tester.tap(find.text('Hide wires'));
    await tester.pump();
    expect(find.text('Show wires'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('List: "1 seat" not "1 seats"; a long seat name is cut with an ellipsis so the task and kind stay readable at 220 px', (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: const [Tokens.dark]),
        home: Scaffold(
            body: SingleChildScrollView(
                child: Column(children: [
          RigGraphPhone(seats: seats, topology: RigTopology.fromJson(conveyorTopology), queue: const [], onOpen: (_) {}),
          SizedBox(
              width: 220,
              child: GraphWireRow(
                  GraphWire('w', 'a', 'b', WireKind.next,
                      item: QueueItem(id: 'qitem-1-ke-E', summary: 's', state: 'pending', sourceSession: 'a@r', destinationSession: 'b@r', updated: DateTime.utc(2026))),
                  GraphCardData('b', 'design.designer.with.a.very.long.name', 0, null, null))),
        ])))));
    expect(find.text('1 seat'), findsWidgets);
    expect(find.text('1 seats'), findsNothing);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('next hop'), findsOneWidget, reason: 'the kind is whole');
  });

  testWidgets('the minimap is a quarter of the graph at most 140 wide, shown only while the graph is dragged, and absent while the whole graph is in view', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
    Future<void> show(double w) async {
      tester.view.physicalSize = Size(w, 900);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(MaterialApp(
          theme: ThemeData(extensions: const [Tokens.dark]),
          home: Scaffold(
              body: SingleChildScrollView(
                  child: RigGraphPhone(seats: seats, topology: RigTopology.fromJson(conveyorTopology), queue: const [], onOpen: (_) {})))));
      await tester.tap(find.text('Graph'));
      await tester.pump();
      await tester.pump();
    }

    await show(390);
    expect(mapOpacity(tester), 0, reason: 'hidden at rest');
    final drag = await tester.startGesture(tester.getCenter(find.byType(InteractiveViewer)));
    await drag.moveBy(const Offset(-40, 0));
    await tester.pump(const Duration(milliseconds: 400));
    expect(mapOpacity(tester), 1, reason: 'shown while dragged');
    await drag.up();
    await tester.pump(const Duration(milliseconds: 500));
    expect(mapOpacity(tester), 1, reason: 'and for a second after');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 400));
    expect(mapOpacity(tester), 0, reason: 'then it fades out');
    final held = await tester.startGesture(tester.getCenter(find.byType(InteractiveViewer)));
    await held.moveBy(const Offset(-40, 0));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.getSize(find.byType(GraphMinimap)).width, lessThanOrEqualTo(148));
    final view = tester.getRect(find.byType(InteractiveViewer));
    expect(tester.getRect(find.byType(GraphMinimap)).bottom, closeTo(view.bottom - 8, 1), reason: 'the minimap sits at the bottom right of the graph area, where it is empty');
    expect(tester.getRect(find.byType(GraphMinimap)).right, closeTo(view.right - 8, 1));
    await held.up();
    await tester.pump(const Duration(seconds: 3));
    await show(1600);
    expect(tester.getSize(find.byType(GraphMinimap)).isEmpty, isTrue, reason: 'everything is in view');
  });

  testWidgets('it opens on the pod with the wire to you even when that task arrives after the seats, with no dead space above; the hint shows once per run', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
    final topo = RigTopology.fromJson(conveyorTopology);
    final impl = seats.firstWhere((s) => s.logicalId == 'impl');
    final ask = QueueItem(id: 'qitem-2-bbbb', summary: 'Approve', state: 'pending', sourceSession: impl.sessionName, destinationSession: 'human@host', updated: DateTime.utc(2026, 12, 15, 9));
    Widget page(List<QueueItem> q) => MaterialApp(
        theme: ThemeData(extensions: const [Tokens.dark]),
        home: Scaffold(body: SingleChildScrollView(child: RigGraphPhone(seats: seats, topology: topo, queue: q, onOpen: (_) {}))));
    await tester.pumpWidget(page(const []));
    await tester.tap(find.text('Graph'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Tap a seat'), findsOneWidget);
    await tester.pumpWidget(page([ask]));
    await tester.pump();
    await tester.pump();
    final model = GraphModel.build(seats, topo, [ask]);
    final routed = RigGraphRouter.route(model.pods.length, model.routerCards, model.routerWires);
    final pod = model.cards.firstWhere((c) => c.id == model.wires.firstWhere((w) => w.kind == WireKind.needsYou).from).pod;
    final m = tester.widget<InteractiveViewer>(find.byType(InteractiveViewer)).transformationController!.value;
    final left = routed.pods[pod].left + m.getTranslation().x;
    expect(left, anyOf(12.0, lessThan(12.0)), reason: 'the asking pod is at the left of the view (or as near as the canvas allows)');
    var drawn = routed.pods.map((r) => r.top).reduce(min);
    final top = drawn + m.getTranslation().y;
    expect(top, closeTo(2, 0.5), reason: 'what is drawn starts at the top: no dead space above');
    await tester.tap(find.text('List'));
    await tester.pump();
    await tester.tap(find.text('Graph'));
    await tester.pump();
    expect(find.textContaining('Tap a seat'), findsNothing, reason: 'the second Graph open in the same run');
  });

  testWidgets('at 320 the chips of the wires leaving the opened pod are cut at the right by no more than a few px', (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
    final topo = RigTopology.fromJson(conveyorTopology);
    final lead = seats.firstWhere((s) => s.logicalId == 'lead'), impl = seats.firstWhere((s) => s.logicalId == 'impl');
    final q = [
      QueueItem(id: 'qitem-1-ke-A', summary: 'a', state: 'pending', sourceSession: lead.sessionName, destinationSession: impl.sessionName, updated: DateTime.utc(2026, 12, 15, 9)),
      QueueItem(id: 'qitem-1-ke-D', summary: 'd', state: 'blocked', sourceSession: lead.sessionName, destinationSession: impl.sessionName, updated: DateTime.utc(2026, 12, 15, 8)),
      QueueItem(id: 'qitem-1-ke-F', summary: 'f', state: 'pending', sourceSession: lead.sessionName, destinationSession: 'person@external', updated: DateTime.utc(2026, 12, 15, 11)),
      QueueItem(id: 'qitem-1-ke-B', summary: 'b', state: 'in-progress', sourceSession: lead.sessionName, destinationSession: impl.sessionName, updated: DateTime.utc(2026, 12, 15, 10)),
    ];
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: const [Tokens.dark]),
        home: Scaffold(body: SingleChildScrollView(child: RigGraphPhone(seats: seats, topology: topo, queue: q, onOpen: (_) {})))));
    await tester.tap(find.text('Graph'));
    await tester.pump();
    await tester.pump();
    final chips = find.byType(WireChip);
    expect(chips, findsWidgets);
    for (final c in chips.evaluate()) {
      final r = tester.getRect(find.byWidget(c.widget));
      expect(r.left, greaterThanOrEqualTo(0));
      if (r.left >= 0 && r.left < 320) expect(r.right, lessThanOrEqualTo(320 + 8), reason: 'a chip in view is cut by no more than the gutter allows: ${r.left}'); // it starts just outside the pod, so a pod that ends 55 px from the edge leaves it a few px short; the view pans
    }
  });
}
