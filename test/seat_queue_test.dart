import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/rig/queue_board.dart' show QueueCard;
import 'package:pocket_rig/ui/rig/seat_queue.dart';

import 'golden/fixtures.dart';

QueueItem _q(String id, String state, {String to = 'impl@conveyor', int minutesOld = 10}) => QueueItem.fromJson({
      'qitemId': id,
      'summary': 'Task $id',
      'state': state,
      'sourceSession': 'lead@conveyor',
      'destinationSession': to,
      'tsCreated': DateTime.now().toUtc().subtract(Duration(minutes: minutesOld)).toIso8601String(),
      'tsUpdated': DateTime.now().toUtc().subtract(Duration(minutes: minutesOld)).toIso8601String(),
    });

void main() {
  final impl = seatFromFixture('r-conveyor', 'impl');
  // A seat the fixture has no rows for.
  final ghost = Seat.fromJson({'nodeId': 'n-ghost', 'rigId': 'r-conveyor', 'logicalId': 'ghost', 'canonicalSessionName': 'ghost@conveyor'});

  test('a seat\'s rows: its own, open only; the current one apart; the queue oldest first', () {
    final rows = seatRows([
      _q('a', 'pending', minutesOld: 5),
      _q('b', 'in-progress'),
      _q('c', 'blocked', minutesOld: 30),
      _q('d', 'done'),
      _q('e', 'pending', to: 'lead@conveyor'),
    ], impl, 'conveyor');
    expect(rows.map((q) => q.id), ['a', 'b', 'c']);
    expect(currentTask(rows)?.id, 'b');
    expect(queuedRows(rows).map((q) => q.id), ['c', 'a']);
    expect(currentTask([_q('a', 'pending')]), isNull);
  });

  Future<void> show(WidgetTester tester, List<Map<String, Object?>> rows, {double width = 390}) async {
    final store = await installFakes();
    queueAdded.addAll(rows);
    tester.view.physicalSize = Size(width, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    fleet.sync(store.hosts);
    await tester.pumpWidget(MaterialApp(home: phone(store, Scaffold(body: ListView(children: [SeatQueue(seat: ghost)])), width: width)));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
  }

  Map<String, Object?> row(String id, String state, int minutes) => {
        'qitemId': id,
        'summary': 'Task $id',
        'state': state,
        'priority': 'routine',
        'sourceSession': 'lead@conveyor',
        'destinationSession': 'ghost@conveyor',
        'tsCreated': DateTime.now().toUtc().subtract(Duration(minutes: minutes)).toIso8601String(),
        'tsUpdated': DateTime.now().toUtc().subtract(Duration(minutes: minutes)).toIso8601String(),
      };

  testWidgets('current task and queue: five rows then + N more; a tap opens the card', (tester) async {
    await show(tester, [row('x0', 'in-progress', 40), for (var i = 1; i <= 7; i++) row('x$i', 'pending', 60 - i)], width: 320);
    expect(find.text('Current task'), findsOneWidget);
    expect(find.text('Task x0'), findsOneWidget);
    expect(find.byType(QueueCard), findsNWidgets(1 + 5));
    expect(find.text('+ 2 more'), findsOneWidget);
    await tester.tap(find.text('Task x1'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Reassign…'), findsOneWidget);
  });

  testWidgets('nothing blank when empty', (tester) async {
    await show(tester, []);
    expect(find.text('No current task'), findsOneWidget);
    expect(find.text('Nothing queued'), findsOneWidget);
  });
}
