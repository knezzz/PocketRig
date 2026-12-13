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
}

String _sig(WidgetTester tester) {
  final docks = tester.widgetList<PermissionDock>(find.byType(PermissionDock));
  if (docks.isEmpty) return '';
  final d = docks.single;
  return '${d.question}|auto:${d.onAllowAuto != null}';
}

void main() {
  late _Cache cache;
  tearDown(() async {
    chatCache = null;
    OpenRigClient.factory = OpenRigClient.new;
    await cache.close();
  });

  /// Opens the lead's chat (the list still says it waits on Bash) with the daemon saying [needs].
  Future<List<String>> open(WidgetTester tester, {required int needs, required List<String> newer}) async {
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
                      if (needs == 0) 'lifecycleState': 'running',
                      'activityState': {
                        ...(j['activityState'] as Map),
                        'needsInput': {'count': needs, 'reason': needs > 0 ? 'Bash: npm run test:integration' : null}
                      }
                    },
                  Map() => {for (final e in j.entries) e.key: edit(e.value)},
                  _ => j,
                };
            return http.Response(jsonEncode(edit(jsonDecode(res.body))), 200);
          }));
    };
    final seen = <String>[];
    void note() {
      final s = _sig(tester);
      if (seen.isEmpty || seen.last != s) seen.add(s);
    }

    await tester.pumpWidget(MaterialApp(
        home: phone(store, ChatScreen(rigName: 'conveyor', seat: seatFromFixture('r-conveyor', 'lead'), asChat: true))));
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

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 12));
  }

  testWidgets('an ask answered while away never shows, though the cache and the list still have it', (tester) async {
    final seen = await open(tester, needs: 0, newer: [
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
    ]);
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
}
