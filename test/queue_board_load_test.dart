import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/main.dart' show AppScope;
import 'package:pocket_rig/ui/rig/queue_board.dart';
import 'package:pocket_rig/ui/rig/work_queue_screen.dart';

import 'golden/fixtures.dart';

void main() {
  testWidgets('until the Needs you feed has loaded once, a board with an ask to a person waits: no card changes its words', (tester) async {
    final store = await installFakes();
    queueAdded.add({'qitemId': 'p1', 'state': 'pending', 'summary': 'Ship 2.4 today?', 'sourceSession': 'lead@conveyor',
        'destinationSession': 'human@kernel', 'tsCreated': DateTime.now().toUtc().toIso8601String()});
    extraAttention.add({'id': 'queue:p1', 'kind': 'action', 'summary': 'Ship 2.4 today?', 'asker': 'lead@conveyor', 'at': DateTime.now().toUtc().toIso8601String()});
    addTearDown(queueAdded.clear);
    addTearDown(extraAttention.clear);
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The feed's first read waits on the daemon's attention answer until [release]: the loading state.
    final release = Completer<void>();
    final inner = OpenRigClient.factory;
    OpenRigClient.factory = (h) => OpenRigClient(h,
        httpClient: MockClient((req) async {
          if (req.url.path == '/api/attention') await release.future;
          final copy = http.Request(req.method, req.url)
            ..headers.addAll(req.headers)
            ..bodyBytes = req.bodyBytes;
          return http.Response.fromStream(await fakeDaemon(h).send(copy));
        }),
        eventSource: ({rigId, replay, lastEventId}) => const Stream.empty());
    addTearDown(() => OpenRigClient.factory = inner);
    AppScope.resetClients();
    fleet.feedFor(homelab)
      ..loaded = false
      ..attention = const [];
    await tester.pumpWidget(MaterialApp(home: phone(store, WorkScreen(rig: rigFromFixture('r-conveyor')), width: 1280, height: 900)));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(fleet.feedFor(homelab).loaded, isFalse, reason: 'the feed has not been read: the loading state');
    expect(find.text('Loading tasks…'), findsOneWidget);
    expect(find.textContaining('Waiting for'), findsNothing, reason: 'neither "for human" nor "for you" yet');
    expect(find.text('Answer'), findsNothing);
    release.complete();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Loading tasks…'), findsNothing);
    expect(find.textContaining('Waiting for you'), findsOneWidget, reason: 'first shown already as yours');
    expect(find.text('Answer'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  test('the board reads every open row and today\'s changes: an old open row behind 600 newer ones still lands in its column', () async {
    final now = DateTime.utc(2026, 12, 14, 12);
    String at(Duration ago) => now.subtract(ago).toIso8601String();
    // The oldest row is still open; 600 newer rows closed, 25 of them in the last 24 hours.
    final rows = <Map<String, Object?>>[
      {'qitemId': 'old', 'state': 'pending', 'summary': 'Old open task', 'destinationSession': 'impl@conveyor', 'tsCreated': at(const Duration(days: 30)), 'tsUpdated': at(const Duration(days: 30))},
      for (var i = 0; i < 600; i++)
        {'qitemId': 'c$i', 'state': 'done', 'summary': 'Closed $i', 'destinationSession': 'impl@conveyor', 'tsCreated': at(Duration(hours: 600 - i)), 'tsUpdated': at(Duration(hours: 599 - i))},
    ];
    final reads = <Map<String, String>>[];
    // As the daemon's /api/queue/list: newest created first, activeOnly = open states, updatedSince, limit (default 100, -1 = all).
    final client = OpenRigClient(homelab,
        httpClient: MockClient((req) async {
          final q = req.url.queryParameters;
          reads.add(q);
          var out = [...rows]..sort((a, b) => '${b['tsCreated']}'.compareTo('${a['tsCreated']}'));
          if (q['activeOnly'] == '1') out = out.where((r) => const {'pending', 'in-progress', 'blocked'}.contains(r['state'])).toList();
          if (q['updatedSince'] case final since?) out = out.where((r) => '${r['tsUpdated']}'.compareTo(since) >= 0).toList();
          final limit = int.parse(q['limit'] ?? '100');
          if (limit >= 0 && out.length > limit) out = out.sublist(0, limit);
          return http.Response(jsonEncode(out), 200);
        }),
        eventSource: ({rigId, replay, lastEventId}) => const Stream.empty());

    // What the old read (the newest 500, any state) would have missed.
    expect((await client.queueHistory('conveyor', limit: 500)).any((q) => q.id == 'old'), isFalse);

    reads.clear();
    final items = await client.queueBoard('conveyor', now: now);
    expect(reads, hasLength(2));
    expect(reads.every((q) => q['limit'] == '-1' && q['rig'] == 'conveyor'), isTrue, reason: 'no cap that can cut open rows');
    final old = items.singleWhere((q) => q.id == 'old');
    expect(boardColumn(old, now), BoardColumn.todo);
    final today = items.where((q) => boardColumn(q, now) == BoardColumn.done).length;
    expect(today, 25, reason: 'the rows closed in the last 24 hours, not the 600');
    expect(items.length, 26, reason: 'each row once');
  });
}
