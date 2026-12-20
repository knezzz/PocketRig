import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/main.dart' show AppScope;
import 'package:pocket_rig/models.dart' show Host;
import 'package:pocket_rig/ui/rig/queue_board.dart';
import 'package:pocket_rig/ui/rig/work_queue_screen.dart';

import 'golden/fixtures.dart';

void main() {
  /// The Work screen at 1280 with one ask to a person (p1) that this person's feed carries. [attention] answers the daemon's
  /// /api/attention: return null to pass it to the fake daemon; it may wait or throw.
  Future<void> open(WidgetTester tester, Future<http.Response?> Function() attention, {Future<http.Response?> Function()? ps, bool Function()? unreachable}) async {
    final store = await installFakes();
    queueAdded.add({'qitemId': 'p1', 'state': 'pending', 'summary': 'Ship 2.4 today?', 'sourceSession': 'lead@conveyor',
        'destinationSession': 'human@kernel', 'tsCreated': DateTime.now().toUtc().toIso8601String()});
    extraAttention.add({'id': 'queue:p1', 'kind': 'action', 'summary': 'Ship 2.4 today?', 'asker': 'lead@conveyor', 'at': DateTime.now().toUtc().toIso8601String()});
    addTearDown(queueAdded.clear);
    addTearDown(extraAttention.clear);
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final inner = OpenRigClient.factory;
    OpenRigClient.factory = (h) => OpenRigClient(h,
        httpClient: MockClient((req) async {
          if (req.url.path == '/api/attention') {
            if (await attention() case final r?) return r;
          }
          if (req.url.path == '/healthz' && (unreachable?.call() ?? false)) return http.Response('down', 503);
          if (req.url.path == '/api/ps' && ps != null) {
            if (await ps() case final r?) return r;
          }
          final copy = http.Request(req.method, req.url)
            ..headers.addAll(req.headers)
            ..bodyBytes = req.bodyBytes;
          return http.Response.fromStream(await fakeDaemon(h).send(copy));
        }),
        eventSource: ({rigId, replay, lastEventId}) => const Stream.empty());
    addTearDown(() => OpenRigClient.factory = inner);
    AppScope.resetClients();
    // The feed as before its first read.
    fleet.feedFor(homelab)
      ..loaded = false
      ..attentionFailed = false
      ..attention = const [];
    await tester.pumpWidget(MaterialApp(home: phone(store, WorkScreen(rig: rigFromFixture('r-conveyor')), width: 1280, height: 900)));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  void neutral() {
    expect(find.text('Couldn\'t check which questions are yours.'), findsOneWidget);
    expect(find.text('Waiting for an answer'), findsOneWidget, reason: 'a line that names no one');
    expect(find.descendant(of: find.byType(QueueCard), matching: find.textContaining('Waiting for you')), findsNothing);
    expect(find.textContaining('Waiting for human'), findsNothing);
    expect(find.text('Answer'), findsNothing);
  }

  testWidgets('until the Needs you feed has loaded once, a board with an ask to a person waits: no card changes its words', (tester) async {
    final release = Completer<void>();
    await open(tester, () async {
      await release.future;
      return null;
    });
    expect(fleet.feedFor(homelab).loaded, isFalse, reason: 'the feed has not been read: the loading state');
    expect(find.text('Loading tasks…'), findsOneWidget);
    expect(find.textContaining('Waiting for'), findsNothing, reason: 'neither "for human" nor "for you" yet');
    expect(find.text('Answer'), findsNothing);
    release.complete();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Loading tasks…'), findsNothing);
    expect(find.descendant(of: find.byType(QueueCard), matching: find.textContaining('Waiting for you')), findsOneWidget, reason: 'first shown already as yours');
    expect(find.text('Answer'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a new ask the feed has not polled yet: the board reads the feed again, so it is amber like on Needs you, never grey first', (tester) async {
    var reads = 0;
    await open(tester, () async {
      // The feed's first read is from before the ask existed.
      if (reads++ == 0) return http.Response('{"items":[]}', 200, headers: {'content-type': 'application/json'});
      return null;
    });
    expect(reads, greaterThan(1), reason: 'the board asked the feed again for the ask it did not have');
    expect(find.descendant(of: find.byType(QueueCard), matching: find.textContaining('Waiting for you')), findsOneWidget);
    expect(find.textContaining('Waiting for human'), findsNothing);
    expect(find.text('Answer'), findsOneWidget);
    await close(tester);
  });

  testWidgets('the first read of the asks fails: the ask names no one, the board says so with Retry, and Retry makes it yours', (tester) async {
    var fail = true;
    await open(tester, () async => fail ? http.Response('{"error":"boom"}', 500) : null);
    expect(find.text('Loading tasks…'), findsNothing);
    neutral();
    // A later poll that fails again changes nothing.
    await tester.pump(const Duration(seconds: 6));
    neutral();
    fail = false;
    await tester.tap(find.text('Retry'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Couldn\'t check which questions are yours.'), findsNothing);
    expect(find.descendant(of: find.byType(QueueCard), matching: find.textContaining('Waiting for you')), findsOneWidget);
    expect(find.text('Answer'), findsOneWidget);
    await close(tester);
  });

  testWidgets('the whole first read fails (/api/ps): the asks are not known either; the next good read may update, after the message', (tester) async {
    var psFails = true;
    await open(tester, () async => null, ps: () async => psFails ? http.Response('{"error":"boom"}', 500) : null, unreachable: () => psFails);
    expect(fleet.feedFor(homelab).attentionFailed, isTrue, reason: 'never read: not known, not "none"');
    expect(find.text('Loading tasks…'), findsNothing);
    neutral();
    psFails = false;
    await fleet.feedFor(homelab).refresh(); // the feed's next poll, now good
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Couldn\'t check which questions are yours.'), findsNothing);
    expect(find.descendant(of: find.byType(QueueCard), matching: find.textContaining('Waiting for you')), findsOneWidget);
    await close(tester);
  });

  test('a host moved to another address or port: its asks are not read yet, so a failed first read there is "not known" again', () async {
    await installFakes();
    var psFails = false;
    final inner = OpenRigClient.factory;
    OpenRigClient.factory = (h) => OpenRigClient(h,
        httpClient: MockClient((req) async {
          if ((req.url.path == '/api/ps' || req.url.path == '/healthz') && psFails) return http.Response('{"error":"boom"}', 500);
          final copy = http.Request(req.method, req.url)
            ..headers.addAll(req.headers)
            ..bodyBytes = req.bodyBytes;
          return http.Response.fromStream(await fakeDaemon(h).send(copy));
        }),
        eventSource: ({rigId, replay, lastEventId}) => const Stream.empty());
    addTearDown(() => OpenRigClient.factory = inner);
    AppScope.resetClients();
    final feed = fleet.feedFor(homelab);
    await feed.refresh();
    expect(feed.attentionFailed, isFalse, reason: 'the asks were read');
    psFails = true;
    feed.updateHost(Host.fromJson({...homelab.toJson(), 'daemonPort': 7434}));
    expect(feed.attentionFailed, isFalse, reason: 'reset with the move');
    await feed.refresh();
    expect(feed.attentionFailed, isTrue, reason: 'the new daemon\'s asks were never read: not known, not "none"');
  });

  testWidgets('/api/ps fails after a good read while the host answers /healthz: the asks still apply, the host is stale, not offline; past two minutes it is offline', (tester) async {
    var psFails = false;
    await open(tester, () async => null, ps: () async => psFails ? http.Response('{"error":"slow"}', 500) : null);
    final feed = fleet.feedFor(homelab);
    expect(feed.rigsAt, isNotNull);
    psFails = true;
    await feed.refresh();
    expect(feed.stale, isTrue);
    expect(feed.error, isNull, reason: 'one failed read is not the host being offline');
    expect(feed.rigsSettled, isFalse, reason: 'a kept list is not settled: Team removed is never said from it');
    expect(feed.attentionFailed, isFalse, reason: 'the asks were read, so they apply');
    feed.rigsAt = DateTime.now().subtract(HostFeed.staleFor + const Duration(seconds: 1));
    await feed.refresh();
    expect(feed.error, isNotNull, reason: 'no good rig list for over two minutes: offline-style, as before');
    expect(feed.stale, isFalse);
    await close(tester);
  });

  testWidgets('/api/ps hangs: the asks apply while it is still pending', (tester) async {
    final never = Completer<void>();
    await open(tester, () async => null, ps: () async {
      await never.future;
      return null;
    });
    expect(fleet.feedFor(homelab).attention.map((i) => i.id), contains('queue:p1'), reason: 'applied the moment they arrive');
    never.complete();
    await close(tester);
  });

  testWidgets('/api/ps and /healthz both fail: the host is offline (error), as before', (tester) async {
    await open(tester, () async => null, ps: () async => http.Response('x', 500), unreachable: () => true);
    final feed = fleet.feedFor(homelab);
    expect(feed.error, isNotNull);
    expect(feed.stale, isFalse);
    await close(tester);
  });

  testWidgets('the first read of the asks hangs: Loading until the client gives up, then the neutral ask and the message', (tester) async {
    final never = Completer<void>();
    await open(tester, () async {
      await never.future;
      return null;
    });
    expect(find.text('Loading tasks…'), findsOneWidget);
    expect(find.textContaining('Waiting for'), findsNothing);
    await tester.pump(const Duration(seconds: 31)); // the client's 30 s timeout
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Loading tasks…'), findsNothing);
    neutral();
    await close(tester);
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
    expect(boardColumn(old, now), BoardColumn.inProgress);
    final today = items.where((q) => boardColumn(q, now) == BoardColumn.done).length;
    expect(today, 25, reason: 'the rows closed in the last 24 hours, not the 600');
    expect(items.length, 26, reason: 'each row once');
  });
}
