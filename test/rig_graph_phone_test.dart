import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/rig/graph_model.dart';
import 'package:pocket_rig/ui/rig/rig_graph_phone.dart';
import 'package:pocket_rig/ui/theme.dart';
import 'golden/fixtures.dart';

void main() {
  testWidgets('phone: the seats by pod as cards, each with its wires; a tap opens the agent; no List | Graph switch', (tester) async {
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
    expect(find.textContaining('Handed over now'), findsWidgets, reason: 'the list shows the wire under the seat');
    expect(find.text('List'), findsNothing);
    expect(find.text('Graph'), findsNothing);
    expect(find.byType(InteractiveViewer), findsNothing);
    await tester.tap(find.text('lead').first);
    expect(opened?.logicalId, 'lead');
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
    expect(find.textContaining('Next step'), findsOneWidget, reason: 'the kind is whole');
  });
}
