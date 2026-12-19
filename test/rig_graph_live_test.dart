import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:pocket_rig/ui/rig/queue_board.dart' show QueueCardDetail;
import 'package:pocket_rig/ui/rig/rig_graph.dart' show WireChip;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' show MockClient;
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/data/event_refetch.dart';
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/rig/rig_graph_live.dart';
import 'package:pocket_rig/ui/theme.dart';

import 'golden/fixtures.dart';

RigEvent ev(String type, Map<String, Object?> data) => RigEvent(seq: 1, type: type, data: {'type': type, ...data});

void main() {
  testWidgets('events make one run 250 ms after the first', (tester) async {
    final runs = <int>[];
    final r = EventRefetch(() => runs.add(1));
    r.poke();
    r.poke();
    r.poke();
    await tester.pump(const Duration(milliseconds: 240));
    expect(runs, isEmpty, reason: 'not before 250 ms');
    await tester.pump(const Duration(milliseconds: 20));
    expect(runs.length, 1, reason: 'three events, one run');
    r.dispose();
  });

  testWidgets('a second run waits until 2 s after the first began', (tester) async {
    var elapsed = Duration.zero;
    final t0 = DateTime(2026);
    final runs = <Duration>[];
    final r = EventRefetch(() => runs.add(elapsed), now: () => t0.add(elapsed));
    Future<void> advance(Duration d) async {
      elapsed += d;
      await tester.pump(d);
    }

    r.poke();
    await advance(const Duration(milliseconds: 250));
    expect(runs, [const Duration(milliseconds: 250)]);
    await advance(const Duration(milliseconds: 300));
    r.poke(); // 550 ms in
    await advance(const Duration(milliseconds: 1000));
    expect(runs.length, 1, reason: 'under 2 s after the first run began');
    await advance(const Duration(milliseconds: 750));
    expect(runs, [const Duration(milliseconds: 250), const Duration(milliseconds: 2300)], reason: '2 s after the first, not 250 ms after the event');
    r.dispose();
  });

  test('which events can move a task of the rig', () {
    expect(movesGraphTask(ev('queue.created', {'sourceSession': 'a@conveyor', 'destinationSession': 'b@conveyor'}), 'conveyor'), isTrue);
    expect(movesGraphTask(ev('queue.claimed', {'destinationSession': 'b@conveyor'}), 'conveyor'), isTrue);
    expect(movesGraphTask(ev('queue.handed_off', {'fromSession': 'a@conveyor', 'toSession': 'b@other'}), 'conveyor'), isTrue);
    expect(movesGraphTask(ev('queue.updated', {'fromState': 'pending', 'toState': 'in-progress', 'actorSession': 'a@conveyor'}), 'conveyor'), isTrue);
    expect(movesGraphTask(ev('queue.updated', {'fromState': 'pending', 'toState': 'pending', 'actorSession': 'watchdog@conveyor'}), 'conveyor'), isFalse,
        reason: 'no change of state');
    expect(movesGraphTask(ev('queue.created', {'sourceSession': 'a@other', 'destinationSession': 'b@other'}), 'conveyor'), isFalse);
    // By id: whoever moved a shown task, and an edit of its summary; not a same-state move with the shown summary.
    expect(movesGraphTask(ev('queue.updated', {'qitemId': 'q1', 'fromState': 'pending', 'toState': 'done', 'actorSession': 'x@other'}), 'conveyor', {'q1': 'A'}), isTrue);
    expect(movesGraphTask(ev('queue.unclaimed', {'qitemId': 'q1'}), 'conveyor', {'q1': 'A'}), isTrue);
    expect(movesGraphTask(ev('queue.updated', {'qitemId': 'q1', 'fromState': 'pending', 'toState': 'pending', 'summary': 'B'}), 'conveyor', {'q1': 'A'}), isTrue);
    expect(movesGraphTask(ev('queue.updated', {'qitemId': 'q1', 'fromState': 'pending', 'toState': 'pending', 'summary': 'A'}), 'conveyor', {'q1': 'A'}), isFalse);
    expect(movesGraphTask(ev('queue.updated', {'qitemId': 'q9', 'fromState': 'pending', 'toState': 'done', 'actorSession': 'x@other'}), 'conveyor', {'q1': 'A'}), isFalse);
    expect(movesGraphTask(ev('agent.activity', {'sessionName': 'a@conveyor'}), 'conveyor'), isFalse);
    // The shown summary is cut (first line, 140 characters, '' for none): the event's is compared cut the same way.
    for (final (raw, shown) in [('first\nsecond', 'first'), ('x' * 200, '${'x' * 140}…'), (null, '')]) {
      expect(movesGraphTask(ev('queue.updated', {'qitemId': 'q1', 'fromState': 'pending', 'toState': 'pending', 'summary': raw}), 'conveyor', {'q1': shown}), isFalse, reason: 'same-state touch, summary $raw');
      expect(movesGraphTask(ev('queue.updated', {'qitemId': 'q1', 'fromState': 'pending', 'toState': 'pending', 'summary': 'edited $raw'}), 'conveyor', {'q1': shown}), isTrue, reason: 'an edit still counts');
    }
  });

  for (final phone in [false, true]) {
    testWidgets('a task made on the rig shows on the graph within the 250 ms and the read, and a failed read keeps what is shown (phone: $phone)', (tester) async {
    tester.view.physicalSize = phone ? const Size(390, 900) : const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    isDesktop = !phone;
    addTearDown(() => isDesktop = false);
    final store = await installFakes();
    final events = StreamController<RigEvent>.broadcast();
    var made = false, fail = false;
    final reads = <String>[];
    final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
    final lead = seats.firstWhere((s) => s.logicalId == 'lead'), impl = seats.firstWhere((s) => s.logicalId == 'impl');
    OpenRigClient.factory = (h) => OpenRigClient(h,
        httpClient: MockClient((req) async {
          if (req.url.path == '/api/queue/list' && req.url.queryParameters['compact'] == '1' && req.url.queryParameters.containsKey('activeOnly')) {
            reads.add('open');
            if (fail) return http.Response('boom', 500);
            return http.Response(
                jsonEncode(made
                    ? [
                        {'qitemId': 'qitem-1-ab12', 'summary': 'New thing', 'state': 'in-progress', 'sourceSession': lead.sessionName, 'destinationSession': impl.sessionName}
                      ]
                    : []),
                200);
          }
          if (req.url.path == '/api/queue/list') return http.Response('[]', 200);
          return fakeDaemon(h).get(req.url);
        }),
        eventSource: ({rigId, replay, lastEventId}) => events.stream);
    AppScope.resetClients();
    await tester.pumpWidget(AppScope(
        store: store,
        child: MaterialApp(
            theme: ThemeData(extensions: const [Tokens.dark]),
            home: Scaffold(
                body: SingleChildScrollView(
                    child: RigGraphLive(rig: rigFromFixture('r-conveyor'), seats: seats, topology: RigTopology.fromJson(conveyorTopology), queue: const [], onOpen: (_) {}))))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('New thing'), findsNothing);
    final before = reads.length;
    made = true;
    events.add(ev('queue.created', {'sourceSession': lead.sessionName, 'destinationSession': impl.sessionName}));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('New thing'), findsNothing, reason: 'the read waits 250 ms for more events');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 50));
    expect(reads.length, before + 1);
    expect(find.textContaining('New thing'), findsWidgets, reason: 'the new task is on the graph');
    if (!phone) {
      // A chip opens the task's details: the card the Work tab opens.
      await tester.tap(find.byType(WireChip).first);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(QueueCardDetail), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 400));
    }
    // A failed read leaves it.
    fail = true;
    await tester.pump(const Duration(seconds: 2));
    events.add(ev('queue.updated', {'fromState': 'in-progress', 'toState': 'done', 'actorSession': impl.sessionName}));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('New thing'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    await events.close();
  });
  }
}
