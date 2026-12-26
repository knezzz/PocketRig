import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/project/project_work.dart';
import 'package:pocket_rig/ui/theme.dart';

import 'golden/fixtures.dart';

void main() {
  testWidgets('a queue event during a load runs one more load after it, not at the next poll', (tester) async {
    final store = await installFakes();
    final events = StreamController<RigEvent>.broadcast();
    addTearDown(events.close);
    var lists = 0;
    var gate = Completer<void>();
    OpenRigClient.factory = (h) => OpenRigClient(
          h,
          httpClient: MockClient((req) async {
            if (req.url.path == '/api/queue/list') {
              lists++;
              if (!gate.isCompleted) await gate.future; // the first load is slow
              return http.Response('[]', 200);
            }
            return fakeDaemon(h).send(http.Request(req.method, req.url)).then(http.Response.fromStream);
          }),
          eventSource: ({rigId, replay, lastEventId}) => events.stream,
        );
    fleet.sync(store.hosts);
    await tester.pumpWidget(AppScope(
      store: store,
      child: MaterialApp(theme: buildTheme(Tokens.light, Brightness.light), home: const Scaffold(body: SingleChildScrollView(child: ProjectWork(path: app)))),
    ));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    final first = lists;
    expect(first, greaterThan(0), reason: 'the first load is waiting on the daemon');
    final rig = fleet.feedFor(homelab).projects.firstWhere((p) => p.path == app).rigs.first.rig.id;
    events.add(RigEvent.fromJson({'type': 'queue.created', 'rigId': rig, 'seq': 1, 'createdAt': '2026-12-20 10:00:00'}));
    await tester.pump(const Duration(seconds: 1)); // the event's reload is asked for while the first load runs
    expect(lists, first, reason: 'no second load at the same time');
    gate.complete();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(lists, greaterThan(first), reason: 'the asked-for load ran after the first ended');
    await tester.pumpWidget(const SizedBox());
    fleet.reset();
    await tester.pump(const Duration(seconds: 5));
  });
}
