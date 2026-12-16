import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/chat/session_log.dart';
import 'package:pocket_rig/data/chat_cache.dart';
import 'package:pocket_rig/ui/blast_radius.dart';
import 'package:pocket_rig/ui/chat/permission_dock.dart';
import 'package:pocket_rig/ui/chat_screen.dart';

import 'golden/fixtures.dart';

// Opening a chat after time away: the cached log and the seat the list had are both old. The actions above the
// message field must not show one set and then another as the log and the daemon catch up.

const _log = '/Users/me/.claude/projects/-Users-me-code-app/sess-lead.jsonl';

String _j(Object o) => jsonEncode(o);
final _cached = [
  _j({'type': 'user', 'uuid': 'u1', 'message': {'content': 'run the integration tests'}}),
  _j({
    'type': 'assistant',
    'uuid': 'a1',
    'message': {
      'id': 'm1',
      'content': [
        {'type': 'tool_use', 'id': 't9', 'name': 'Bash', 'input': {'command': 'npm run test:integration'}}
      ]
    }
  }),
];

class _Cache extends ChatCache {
  _Cache(this.canned) : super(NativeDatabase.memory());
  final CachedChat canned;
  @override
  Future<CachedChat?> load(String hostId, String key) async => canned;
}

/// Resumes after the cache, waits for [gate], then sends [newer] (what was written while the person was away).
class _Tail extends SessionLogTail {
  _Tail(super.host, super.path);
  static var gate = Completer<void>();
  static var newer = <String>[];
  @override
  Future<void> start() async {
    await gate.future;
    reportStatus('live');
    if (newer.isNotEmpty) feed(Uint8List.fromList(utf8.encode('${newer.join('\n')}\n')));
  }

  @override
  void reopen() {
    super.reopen();
    start();
  }
}

/// What the daemon says the lead waits on.
var _needs = 0;

String _sig(WidgetTester tester) {
  final docks = tester.widgetList<PermissionDock>(find.byType(PermissionDock));
  if (docks.isEmpty) return '';
  final d = docks.single;
  return '${d.question}|auto:${d.onAllowAuto != null}';
}

/// The Bash call answered and the turn finished, written while the person was away.
final _answered = [
  _j({
    'type': 'user',
    'uuid': 'r9',
    'message': {
      'content': [
        {'type': 'tool_result', 'tool_use_id': 't9', 'content': 'ok'}
      ]
    }
  }),
  _j({'type': 'assistant', 'uuid': 'a2', 'message': {'id': 'm2', 'content': [{'type': 'text', 'text': 'All green.'}]}}),
];

/// The actions seen, each change once, while the gated log and the slow daemon catch up.
Future<List<String>> settle(WidgetTester tester) async {
  final seen = <String>[];
  void note() {
    final s = _sig(tester);
    if (seen.isEmpty || seen.last != s) seen.add(s);
  }

  for (var i = 0; i < 10; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 100));
    note();
  }
  _Tail.gate.complete();
  for (var i = 0; i < 50; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 100));
    note();
  }
  return seen;
}

void main() {
  late _Cache cache;
  tearDown(() async {
    chatCache = null;
    OpenRigClient.factory = OpenRigClient.new;
    await cache.close();
  });

  /// The app's fakes: the cache, the gated log and the slow daemon saying [needs].
  Future<dynamic> fakes({required int needs, required List<String> newer}) async {
    _needs = needs;
    final store = await installFakes();
    cache = _Cache(CachedChat(_log, 4096, false, _cached));
    chatCache = cache;
    _Tail.gate = Completer<void>();
    _Tail.newer = newer;
    SessionLogTail.factory = _Tail.new;
    OpenRigClient.factory = (h) {
      final inner = fakeDaemon(h);
      return OpenRigClient(h,
          eventSource: ({rigId, replay, lastEventId}) => const Stream.empty(),
          httpClient: MockClient((req) async {
            // The daemon over a phone link: answers take a moment.
            await Future<void>.delayed(const Duration(milliseconds: 300));
            final res = await inner.get(req.url);
            if (!req.url.path.endsWith('/nodes')) return res;
            Object? edit(Object? j) => switch (j) {
                  List() => [for (final e in j) edit(e)],
                  Map() when j['logicalId'] == 'lead' => {
                      ...j,
                      if (_needs == 0) 'lifecycleState': 'running',
                      'activityState': {
                        ...(j['activityState'] as Map),
                        'needsInput': {'count': _needs, 'reason': _needs > 0 ? 'Bash: npm run test:integration' : null}
                      }
                    },
                  Map() => {for (final e in j.entries) e.key: edit(e.value)},
                  _ => j,
                };
            return http.Response(jsonEncode(edit(jsonDecode(res.body))), 200);
          }));
    };
    return store;
  }

  /// Opens the lead's chat (the list still says it waits on Bash) with the daemon saying [needs].
  Future<List<String>> open(WidgetTester tester, {required int needs, required List<String> newer}) async {
    final store = await fakes(needs: needs, newer: newer);
    await tester.pumpWidget(MaterialApp(
        home: phone(store, ChatScreen(rigName: 'conveyor', seat: seatFromFixture('r-conveyor', 'lead'), asChat: true))));
    return settle(tester);
  }

  /// The app goes to the background with the chat open, [whileAway] happens, and the app comes back.
  Future<List<String>> awayAndBack(WidgetTester tester, void Function() whileAway) async {
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    _Tail.gate = Completer<void>();
    whileAway();
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    // Some listener in this tree, not the chat's, is still notified after its dispose (it happens with the chat's own
    // listener taken out too): only that is let through.
    final e = tester.takeException();
    expect(e == null || '$e'.contains('AppLifecycleListener was used after being disposed'), isTrue, reason: '$e');
    return settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 12));
  }

  testWidgets('the dock measures in the folder the log last saw (a cd between calls), else the seat\'s own', (tester) async {
    final launch = seatFromFixture('r-conveyor', 'lead').cwd;
    await open(tester, needs: 1, newer: [
      _j({'type': 'assistant', 'uuid': 'a3', 'cwd': '/Users/me/code/app/packages/web', 'message': {'id': 'm3', 'content': [{'type': 'text', 'text': 'Running it.'}]}}),
    ]);
    expect(tester.widget<BlastRadius>(find.byType(BlastRadius)).cwd, '/Users/me/code/app/packages/web');
    await close(tester);

    await open(tester, needs: 1, newer: const []);
    expect(tester.widget<BlastRadius>(find.byType(BlastRadius)).cwd, launch, reason: 'no cwd in the log: the launch folder');
    await close(tester);
  });

  testWidgets('an ask answered while away never shows, though the cache and the list still have it', (tester) async {
    final seen = await open(tester, needs: 0, newer: _answered);
    expect(seen.where((s) => s.isNotEmpty), isEmpty, reason: 'actions seen while loading: $seen');
    await close(tester);
  });

  testWidgets('a real pending ask shows once, with its final buttons, and stays', (tester) async {
    final seen = await open(tester, needs: 1, newer: const []);
    final shown = seen.where((s) => s.isNotEmpty).toList();
    expect(shown, hasLength(1), reason: 'one set of actions, not one then another: $seen');
    expect(shown.single, contains('auto:false'), reason: 'the lead is already in Auto: no "Allow & switch to auto"');
    expect(seen.last, shown.single, reason: 'the real ask is not hidden');
    await close(tester);
  });

  testWidgets('back in the app with the chat open: an ask answered while away goes, the old buttons don\'t stay up meanwhile',
      (tester) async {
    chatSettleAfterAway = Duration.zero; // a long time away
    addTearDown(() => chatSettleAfterAway = const Duration(seconds: 30));
    expect((await open(tester, needs: 1, newer: const [])).last, isNotEmpty, reason: 'the ask is up when the app goes away');
    final seen = await awayAndBack(tester, () {
      _needs = 0;
      _Tail.newer = _answered;
    });
    expect(seen.where((s) => s.isNotEmpty), isEmpty, reason: 'actions seen on coming back: $seen');
    await close(tester);
  });

  testWidgets('back in the app after a long time, the ask still pending: it shows again, once, and stays', (tester) async {
    chatSettleAfterAway = Duration.zero;
    addTearDown(() => chatSettleAfterAway = const Duration(seconds: 30));
    final before = (await open(tester, needs: 1, newer: const [])).last;
    final seen = await awayAndBack(tester, () => _Tail.newer = const []);
    expect(seen.where((s) => s.isNotEmpty).toSet(), {before}, reason: 'the same buttons, never a different set: $seen');
    expect(seen.last, before, reason: 'the real ask is not hidden');
    await close(tester);
  });

  testWidgets('a quick switch out of the app and back: a pending ask\'s buttons stay up, no blink', (tester) async {
    final before = (await open(tester, needs: 1, newer: const [])).last;
    expect(before, isNotEmpty);
    final seen = await awayAndBack(tester, () => _Tail.newer = const []);
    expect(seen, [before], reason: 'the same buttons the whole time: $seen');
    await close(tester);
  });

  testWidgets('a pager neighbour first shown just after a return to the app still shows a real ask within 6 s, its log stuck',
      (tester) async {
    final store = await fakes(needs: 1, newer: const []);
    var active = false;
    late StateSetter flip;
    await tester.pumpWidget(MaterialApp(
        home: phone(
            store,
            Scaffold(
                body: StatefulBuilder(builder: (_, set) {
              flip = set;
              return ChatPage(rigName: 'conveyor', seat: seatFromFixture('r-conveyor', 'lead'), embedded: true, active: active);
            })))));
    await awayAndBack(tester, () {}); // never started while the app was away and back; the log never opens (gate stays shut)
    _Tail.gate = Completer<void>();
    flip(() => active = true);
    final seen = <String>[];
    for (var i = 0; i < 80; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 100));
      seen.add(_sig(tester));
    }
    expect(seen.last, isNotEmpty, reason: 'the 6 s fallback shows the ask though the log never caught up');
    expect(seen.indexWhere((s) => s.isNotEmpty), lessThanOrEqualTo(62), reason: 'within about 6 s of becoming active');
    await close(tester);
  });
}
