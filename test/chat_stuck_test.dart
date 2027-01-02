import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/chat/session_log.dart';
import 'package:pocket_rig/chat/transcript.dart';
import 'package:pocket_rig/data/chat_cache.dart';
import 'package:pocket_rig/data/outbox.dart';
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/chat/message_views.dart';
import 'package:pocket_rig/ui/chat_screen.dart';
import 'package:pocket_rig/ui/theme.dart';

import 'golden/fixtures.dart';

late _Tail _tail;

/// What the log gets while a send is on its way.
void Function()? _onSend;

class _Tail extends SessionLogTail {
  _Tail(super.host, super.path) {
    _tail = this;
  }
  @override
  Future<void> start() async {
    reportStatus('live');
    say([for (var i = 0; i < 40; i++) _line('u$i', 'user', 'Message $i, long enough to take up a line or two of the chat')]);
  }

  void drop() => reportStatus('reconnecting');

  void say(List<String> lines) => feed(Uint8List.fromList(utf8.encode('${lines.join('\n')}\n')));
}

String _line(String uuid, String type, Object content) => jsonEncode({
      'type': type,
      'uuid': uuid,
      'timestamp': '2026-01-01T00:00:00Z',
      'message': {'id': 'm$uuid', 'content': content},
    });

final _seat = Seat(rigId: 'r-conveyor', logicalId: 'lead', sessionName: 'conveyor-lead', runtime: 'claude-code');

Future<void> _wait(WidgetTester t, [int n = 20]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _open(WidgetTester t, {double dpr = 1, String activity = 'idle-at-prompt'}) async {
  t.view.physicalSize = const Size(390, 844);
  t.view.devicePixelRatio = dpr;
  addTearDown(t.view.reset);
  animateStatusSpinners = false;
  final store = await installFakes();
  SessionLogTail.factory = _Tail.new;
  OpenRigClient.factory = (h) {
    final inner = fakeDaemon(h);
    return OpenRigClient(h,
        eventSource: ({rigId, replay, lastEventId}) => const Stream.empty(),
        httpClient: MockClient((req) async {
          if (req.url.path.endsWith('/send')) {
            _onSend?.call();
            await Future<void>.delayed(const Duration(milliseconds: 300));
            return http.Response('{"ok":true}', 200);
          }
          final res = await inner.get(req.url);
          if (!req.url.path.endsWith('/nodes')) return res;
          Object? edit(Object? j) => switch (j) {
                List() => [for (final e in j) edit(e)],
                Map() when j['logicalId'] == 'lead' => {
                    ...j,
                    'lifecycleState': 'running',
                    'activityState': {
                      'activity': activity,
                      'needsInput': {'count': 0, 'reason': null}
                    },
                  },
                Map() => {for (final e in j.entries) e.key: edit(e.value)},
                _ => j,
              };
          return http.Response(jsonEncode(edit(jsonDecode(res.body))), 200);
        }));
  };
  await t.pumpWidget(MaterialApp(home: phone(store, ChatScreen(rigName: 'conveyor', seat: _seat, asChat: true))));
  await _wait(t);
}

Future<void> _send(WidgetTester t, String s) async {
  await t.enterText(find.descendant(of: find.byType(Composer), matching: find.byType(TextField)), s);
  await t.pump();
  t.widget<Composer>(find.byType(Composer)).onSend();
  await _wait(t, 5);
}

ScrollPosition _pos(WidgetTester t) =>
    t.stateList<ScrollableState>(find.ancestor(of: find.byType(UserBubble).first, matching: find.byType(Scrollable))).firstWhere((s) => s.position.axis == Axis.vertical && s.widget.controller != null).position;

String outKeyOf(WidgetTester t) => '${AppScope.read(t.element(find.byType(Composer))).active?.id}|${chatKey(_seat)}';

Future<void> _scrolls(WidgetTester t) async {
  _pos(t).jumpTo(0);
  await _wait(t, 3);
  await t.dragFrom(const Offset(200, 300), const Offset(0, 250));
  await _wait(t, 5);
  expect(_pos(t).pixels, greaterThan(200));
  _pos(t).jumpTo(0);
  await _wait(t, 3);
  expect(t.takeException(), isNull);
}

Future<void> _close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 15));
}

Iterable<UserBubble> _faded(WidgetTester t) => t.widgetList<UserBubble>(find.byType(UserBubble)).where((b) => b.pending);

void main() {
  tearDown(() => outbox = Outbox());

  test('messages made together have their own ids', () {
    expect({for (var i = 0; i < 500; i++) OutMessage('x').id}, hasLength(500));
  });

  testWidgets('unsent messages read back after a restart: each can be deleted and the chat still scrolls', (t) async {
    await _open(t);
    final dir = Directory.systemTemp.createTempSync('stuck');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/outbox.json')
      ..writeAsStringSync(jsonEncode({outKeyOf(t): ['alpha', 'beta', 'gamma', 'delta']}));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 15));
    outbox = Outbox(file: file)..load();
    await _open(t);
    for (final text in ['beta', 'delta', 'alpha', 'gamma']) {
      await _scrolls(t);
      await t.tap(find.descendant(
          of: find.ancestor(of: find.text(text), matching: find.byType(Unsent)), matching: find.text('Delete')));
      await _wait(t, 5);
      expect(t.takeException(), isNull);
      expect(find.text(text), findsNothing);
    }
    expect(outbox.of(outKeyOf(t)), isEmpty);
    await _scrolls(t);
    await _close(t);
  });

  testWidgets('the same message sent twice and never read: each can be hidden and the chat still scrolls', (t) async {
    await _open(t);
    await _send(t, 'alpha');
    await _send(t, 'alpha');
    expect(_faded(t), hasLength(2));
    // A row under them goes away: the list moves them, by their keys.
    outbox.send(outKeyOf(t), 'beta', () async => throw Exception('no route'));
    await _wait(t, 110);
    await _scrolls(t);
    await t.tap(find.text('Delete'));
    await _wait(t, 5);
    expect(t.takeException(), isNull);
    for (var left = 2; left > 0; left--) {
      expect(find.text("Sent. lead hasn't read it yet"), findsNWidgets(left));
      await t.tap(find.text('Hide').last);
      await _wait(t, 5);
      expect(t.takeException(), isNull);
      await _scrolls(t);
    }
    expect(_faded(t), isEmpty);
    await _close(t);
  });

  testWidgets('a message read mid-turn, and a slash command, take the place of their faded bubbles', (t) async {
    await _open(t);
    await _send(t, 'use the blue one');
    await _send(t, '/compact');
    expect(_faded(t), hasLength(2));
    _tail.say([
      jsonEncode({
        'type': 'attachment',
        'uuid': 'q1',
        'timestamp': '2026-01-01T00:00:00Z',
        'attachment': {
          'type': 'queued_command',
          'commandMode': 'prompt',
          'prompt': '<pasted_content id="1">\nuse the blue one\n</pasted_content id="1">',
        },
      }),
      _line('c1', 'user', '<command-name>/compact</command-name>'),
    ]);
    await _wait(t, 5);
    expect(_faded(t), isEmpty);
    expect(find.text('use the blue one'), findsOneWidget);
    await _close(t);
  });

  testWidgets('an older message with the same words is not the echo; one that lands before the send returns is', (t) async {
    await _open(t);
    _tail.say([_line('old', 'user', 'yes, all of it')]);
    await _wait(t, 5);
    await _send(t, 'yes');
    _tail.say([_line('a1', 'assistant', [{'type': 'text', 'text': 'Working on it'}])]);
    await _wait(t, 5);
    expect(_faded(t), hasLength(1), reason: 'not read yet');
    _onSend = () => _tail.say([jsonEncode({'type': 'system', 'uuid': 'c2', 'content': '<command-name>/model</command-name>\n<command-message>model</command-message>\n<command-args>opus</command-args>'})]);
    addTearDown(() => _onSend = null);
    await _send(t, '/model opus');
    expect(_faded(t).map((b) => b.text), ['yes']);
    await _wait(t, 110);
    expect(find.text("Sent. lead hasn't read it yet"), findsOneWidget);
    _tail.drop();
    await _wait(t, 3);
    expect(find.text("Sent. lead hasn't read it yet"), findsNothing);
    expect(find.text('Sent'), findsOneWidget);
    expect(find.text('Hide'), findsOneWidget);
    await _close(t);
  });

  test('queued messages survive the cache; a meta one and a task notice stay out', () {
    String q(String uuid, Map<String, Object?> a) => jsonEncode({'type': 'attachment', 'uuid': uuid, 'attachment': {'type': 'queued_command', ...a}});
    final lines = [
      q('1', {'commandMode': 'prompt', 'prompt': 'hello'}),
      q('5', {'commandMode': 'prompt', 'prompt': [{'type': 'text', 'text': 'see this'}, {'type': 'image', 'source': {'data': 'PIXELS'}}]}),
      q('2', {'commandMode': 'prompt', 'prompt': 'from a helper', 'isMeta': true}),
      q('3', {'commandMode': 'task-notification', 'prompt': '<task-notification></task-notification>'}),
      jsonEncode({'type': 'attachment', 'uuid': '4', 'attachment': {'type': 'other'}}),
    ];
    expect(lines.map(slimLogLine).join(), isNot(contains('PIXELS')), reason: 'the cache keeps no images');
    for (final l in [lines, [for (final l in lines) slimLogLine(l)]]) {
      expect((ChatTranscript()..addAll(l)).items.map((i) => (i as UserMessage).text), ['hello', 'see this']);
    }
  });
}
