// Goldens for the Questions tab (docs/questions-tab-2026-12-13.md): the agent's asks in the Mac dock's width, light and dark.
//
//   flutter test test/golden/questions_golden_test.dart --update-goldens   # regenerate
import 'dart:convert';

import 'package:alchemist/alchemist.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/data/host_store.dart';
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/models.dart' show Seat;
import 'package:pocket_rig/ui/common.dart' show debugAgoClock;
import 'package:pocket_rig/ui/questions_tab.dart';

import 'fixtures.dart';

const _lead = 'lead@conveyor';
final _seat = Seat(rigId: 'rig-conveyor', logicalId: 'lead', sessionName: _lead);
final _now = DateTime.utc(2026, 12, 13, 22, 0);

Map<String, Object?> _q(String id, String text, List<(String, String, bool)> options) => {
      'id': id,
      'question': text,
      'options': [for (final (oid, label, rec) in options) {'id': oid, 'label': label, if (rec) 'recommended': true}]
    };

final _ship = _q('ship', 'Ship 2.4 today without it?', [('now', 'Ship now, fix it in 2.4.1', true), ('wait', 'Wait for the fix', false)]);
final _card = _q('card', 'Which card for the staging tests?', [('sandbox', 'Use the sandbox key', true), ('skip', 'Skip the payment tests', false)]);

Map<String, Object?> _row(String id, String summary, String state, Duration age,
        {List<Map<String, Object?>>? questions, Map<String, Object?> answers = const {}, String body = ''}) =>
    {
      'qitemId': id,
      'state': state,
      'sourceSession': _lead,
      'destinationSession': 'person@external',
      'humanIntent': null,
      'summary': summary,
      'body': body,
      'tsCreated': _now.subtract(age).toIso8601String(),
      'tsUpdated': _now.subtract(age).add(const Duration(minutes: 17)).toIso8601String(),
      'humanQuestions': questions ?? [_card],
      'humanAnswers': answers,
    };

final _rows = [
  _row('q-open', 'Release 2.4', 'pending', const Duration(minutes: 12), questions: [_ship]),
  _row('q-card', 'Which card for the staging tests', 'done', const Duration(hours: 3),
      answers: {'card': 'sandbox'}, body: 'Staging rejects the test card. Use the sandbox key, or skip the payment tests?'),
  _row('q-retry', 'Name for the retry setting', 'done', const Duration(days: 1),
      questions: [_q('name', 'Name for the retry setting?', [])],
      answers: {
        'name': {'kind': 'typed-reply', 'text': 'maxRetries, default 3'}
      }),
  _row('q-merge', 'Merge #41 without a second review', 'canceled', const Duration(days: 1, hours: 2)),
];

late HostStore _store;

/// The fake daemon: [rows] the lead sent, [open] in the feed and the Core app.
void _daemon(List<Map<String, Object?>> rows, {bool open = true, bool longUpdate = false}) {
  extraAttention = [
    if (open)
      {
        'id': 'queue:q-open',
        'kind': 'action',
        'recipient': 'person@external',
        'answer': {'verb': 'answer', 'actorSession': 'person@external'},
        'asker': _lead,
        'humanQuestions': [_ship],
        'humanAnswers': {},
        'summary': 'Release 2.4',
        'at': _now.subtract(const Duration(minutes: 12)).toIso8601String(),
        'revision': 'r1',
      },
    if (longUpdate)
      {'id': 'queue-update:up-long', 'kind': 'update', 'recipient': 'person@external', 'asker': _lead, 'summary': 'Release notes for 2.4', 'at': _now.subtract(const Duration(minutes: 30)).toIso8601String()},
  ];
  OpenRigClient.factory = (h) => OpenRigClient(h,
      httpClient: MockClient((req) async {
        final p = req.url.path, q = req.url.queryParameters;
        if (p == '/api/queue/list' && q['sourceSession'] == _lead) return http.Response(jsonEncode(rows), 200);
        if (p == '/api/queue/up-long') {
          return http.Response(jsonEncode({'qitemId': 'up-long', 'summary': 'Release notes for 2.4', 'body': [for (var i = 1; i <= 45; i++) 'Line $i: the retry change in router.ts, covered by the integration suite on staging.'].join('\n')}), 200);
        }
        if (p == '/api/queue/q-card') {
          return http.Response(
              jsonEncode({
                'answers': [
                  {'by': 'person@external', 'at': _now.subtract(const Duration(hours: 3)).add(const Duration(minutes: 17)).toIso8601String(), 'text': ''}
                ]
              }),
              200);
        }
        if (p == '/api/apps/v1/capabilities') return http.Response('{"contract":"openrig.core-app","version":1}', 200);
        if (p == '/api/gateway/participants') {
          return http.Response('{"participants":[{"id":"p","address":"person@external"}],"default":{"id":"p"}}', 200);
        }
        if (p == '/api/apps/v1/credentials') return http.Response('{"credentialId":"c1","token":"orapp_x"}', 201);
        if (p == '/api/apps/v1/needs-me') {
          return http.Response(
              jsonEncode({
                'requests': [
                  if (open)
                    {
                      'requestId': 'q-open',
                      'asker': _lead,
                      'askedPerson': 'person@external',
                      'body': 'The refund fix needs one more day.',
                      'decisionRevision': 'r1',
                      'episodeKey': 'e1',
                      'askedAt': _now.subtract(const Duration(minutes: 12)).toIso8601String(),
                      'questions': [_ship],
                      'humanAnswers': {},
                      'answer': {'job': 'human-answer', 'forms': ['option', 'typed-reply']},
                    }
                ]
              }),
              200);
        }
        final copy = http.Request(req.method, req.url)
          ..headers.addAll(req.headers)
          ..bodyBytes = req.bodyBytes;
        return http.Response.fromStream(await fakeDaemon(h).send(copy));
      }),
      eventSource: ({rigId, replay, lastEventId}) => const Stream.empty());
  AppScope.resetClients();
  SeatAsks.reset();
  fleet.sync(_store.hosts);
}

void _board(String fileName, String title, {Future<void> Function(WidgetTester tester)? after, double width = 320, double height = 900}) {
  Widget panel() => Scaffold(body: QuestionsPanel(host: homelab, seat: _seat, feed: fleet.feedFor(homelab)));
  goldenTest(
    title,
    fileName: fileName,
    pumpBeforeTest: (tester) async {
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      if (after != null) await after(tester);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    },
    builder: () => GoldenTestGroup(columns: width > 400 ? 1 : 2, children: [
      GoldenTestScenario(name: 'light', child: phone(_store, panel(), height: height, width: width)),
      GoldenTestScenario(name: 'dark', child: phone(_store, panel(), dark: true, height: height, width: width)),
    ]),
  );
}

void main() {
  final inner = OpenRigClient.factory;
  setUp(() async {
    _store = await installFakes();
    debugAgoClock = _now;
  });
  tearDown(() {
    OpenRigClient.factory = inner;
    debugAgoClock = null;
  });

  group('questions', () {
    setUp(() => _daemon(_rows));
    _board('2e_questions', 'Questions tab: one waiting, the answered list with one row unfolded', after: (tester) async {
      final row = find.text('Which card for the staging tests');
      for (var i = 0; i < row.evaluate().length; i++) {
        await tester.tap(row.at(i));
      }
    });
  });

  // A long update in full (45 lines, nothing cut) with the reply box under it, on a phone at 320 and on the Mac.
  group('questions long update', () {
    setUp(() => _daemon(_rows, longUpdate: true));
    for (final (name, w) in [('320', 320.0), ('mac', 640.0)]) {
      _board('2e_questions_long_$name', 'Questions tab: a long update in full with its reply box ($name)', width: w, height: 3400, after: (tester) async {
        await tester.enterText(find.byType(TextField).last, 'Thanks, I read all of it.');
        await tester.pump();
      });
    }
  });

  group('questions empty', () {
    setUp(() => _daemon(const [], open: false));
    _board('2e_questions_empty', 'Questions tab: nothing asked yet');
  });
}
