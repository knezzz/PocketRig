import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/inbox/core_ask_card.dart';
import 'package:pocket_rig/ui/questions_tab.dart';
import 'package:pocket_rig/ui/status_shape.dart';
import 'package:pocket_rig/ui/tab_strip.dart';
import 'package:pocket_rig/ui/theme.dart' show Tokens;

import 'golden/fixtures.dart';

// The Questions tab: a team agent's asks to the person, the open ones answerable as in Needs you, the closed ones folded.

const lead = 'orch-lead@conveyor';
final seat = Seat(rigId: 'rig-conveyor', logicalId: 'orch.lead', sessionName: lead);

Map<String, Object?> _q(String id, String text) => {
      'id': id,
      'question': text,
      'options': [
        {'id': 'sandbox', 'label': 'Use the sandbox key', 'recommended': true},
        {'id': 'skip', 'label': 'Skip the payment tests'},
      ]
    };

/// A queue row [lead] sent, as /api/queue/list has it.
Map<String, Object?> _row(String id,
        {String state = 'done',
        String to = 'luka@external',
        String? intent,
        Map<String, Object?> answers = const {},
        String at = '2026-12-13T18:45:00.000Z'}) =>
    {
      'qitemId': id,
      'state': state,
      'sourceSession': lead,
      'destinationSession': to,
      'humanIntent': intent,
      'summary': 'Ask $id',
      'body': 'Staging rejects the test card.',
      'tsCreated': at,
      'tsUpdated': '2026-12-13T19:02:00.000Z',
      'humanQuestions': [_q('card', 'Which card for $id?')],
      'humanAnswers': answers,
    };

/// The open ask, as the attention feed and the Core app have it.
Map<String, Object?> get _feedItem => {
      'id': 'queue:open-1',
      'kind': 'action',
      'recipient': 'luka@external',
      'answer': {'verb': 'answer', 'actorSession': 'luka@external'},
      'asker': lead,
      'humanQuestions': [_q('card', 'Ship 2.4 today?')],
      'humanAnswers': {},
      'summary': 'Release 2.4',
      'at': '2026-12-13T19:30:00.000Z',
      'revision': 'r1',
    };

Map<String, Object?> get _request => {
      'requestId': 'open-1',
      'asker': lead,
      'askedPerson': 'luka@external',
      'body': 'Release 2.4',
      'decisionRevision': 'r1',
      'episodeKey': 'e1',
      'questions': [_q('card', 'Ship 2.4 today?')],
      'humanAnswers': {},
      'answer': {'job': 'human-answer', 'forms': ['option', 'typed-reply']},
    };

void main() {
  late List<Map<String, Object?>> sent;
  var queueDown = false;

  /// The panel (or [child]) for [seat] on homelab, with [open] asks in the feed and [rows] the lead sent.
  Future<void> mount(WidgetTester tester, {bool open = true, List<Map<String, Object?>>? rows, Widget? child}) async {
    tester.view.physicalSize = const Size(390, 8000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = await installFakes();
    SeatAsks.reset();
    extraAttention = [if (open) _feedItem];
    sent = rows ??
        [
          _row('open-1', state: 'pending', at: '2026-12-13T19:30:00.000Z'),
          _row('a-chose', answers: {'card': 'sandbox'}, at: '2026-12-13T18:45:00.000Z'),
          _row('a-typed', answers: {
            'card': {'kind': 'typed-reply', 'text': 'maxRetries, default 3'}
          }, at: '2026-12-12T10:00:00.000Z'),
          _row('a-withdrawn', state: 'canceled', at: '2026-12-11T10:00:00.000Z'),
          _row('fyi', intent: 'update'),
          _row('work', to: 'impl@conveyor'),
        ];
    final inner = OpenRigClient.factory;
    OpenRigClient.factory = (h) => OpenRigClient(h,
        httpClient: MockClient((req) async {
          final p = req.url.path, q = req.url.queryParameters;
          if (p == '/api/queue/list' && q['sourceSession'] == lead) {
            if (queueDown) return http.Response('{"error":"down"}', 503);
            final to = q['destinationSession'];
            final limit = int.parse(q['limit'] ?? '100');
            return http.Response(jsonEncode([for (final r in sent) if (to == null || r['destinationSession'] == to) r].take(limit).toList()), 200);
          }
          if (p == '/api/queue/a-chose') {
            return http.Response(
                jsonEncode({
                  ..._row('a-chose'),
                  'answers': [
                    {'by': 'luka@external', 'at': '2026-12-13T19:02:00.000Z', 'text': 'Use the sandbox key'}
                  ]
                }),
                200);
          }
          if (req.method == 'POST' && p.startsWith('/api/apps/v1/answers/')) {
            return http.Response('{"submission":{"state":"committed","outcome":"answered"}}', 200);
          }
          if (p == '/api/apps/v1/capabilities') return http.Response('{"contract":"openrig.core-app","version":1}', 200);
          if (p == '/api/gateway/participants') {
            return http.Response('{"participants":[{"id":"p","address":"luka@external"}],"default":{"id":"p"}}', 200);
          }
          if (p == '/api/apps/v1/credentials') return http.Response('{"credentialId":"c1","token":"orapp_x"}', 201);
          if (p == '/api/apps/v1/needs-me') return http.Response(jsonEncode({'requests': open ? [_request] : []}), 200);
          final copy = http.Request(req.method, req.url)
            ..headers.addAll(req.headers)
            ..bodyBytes = req.bodyBytes;
          return http.Response.fromStream(await fakeDaemon(h).send(copy));
        }),
        eventSource: ({rigId, replay, lastEventId}) => const Stream.empty());
    addTearDown(() {
      OpenRigClient.factory = inner;
      queueDown = false;
    });
    AppScope.resetClients();
    fleet.sync(store.hosts);
    await tester.pumpWidget(MaterialApp(
        home: phone(
            store,
            Builder(
                builder: (context) => Scaffold(
                    body: child ?? QuestionsPanel(host: homelab, seat: seat, feed: fleet.feedFor(homelab)))))));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('open asks first as the Needs you card, then the closed ones folded; FYIs and work between seats left out',
      (tester) async {
    await mount(tester);
    expect(openAsksOf(fleet.feedFor(homelab), seat), hasLength(1));
    expect(find.text('Waiting for you'), findsOneWidget);
    expect(find.byType(CoreAskCard), findsOneWidget);
    expect(find.text('Ship 2.4 today?'), findsOneWidget);
    // Recommended: the one filled button, and written out under the buttons.
    expect(find.widgetWithText(FilledButton, 'Use the sandbox key'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Skip the payment tests'), findsOneWidget);
    expect(find.text('Recommended by orch-lead: Use the sandbox key'), findsOneWidget);

    expect(find.text('Answered and closed, 3'), findsOneWidget);
    expect(find.text('You chose Use the sandbox key'), findsOneWidget);
    expect(find.text('You replied: "maxRetries, default 3"'), findsOneWidget);
    expect(find.text('Withdrawn before an answer'), findsOneWidget);
    expect(find.text('Ask fyi'), findsNothing);
    expect(find.text('Ask work'), findsNothing);
    expect(SeatAsks.of(homelab, lead).total, 4, reason: 'every ask, open or closed: the tab says Questions 4');
    expect(questionsLine(4, 1), '4 asked, 1 waiting for you');
  });

  testWidgets('a tap unfolds a past ask: its question, the options with the chosen one, Recommended, and who answered when',
      (tester) async {
    await mount(tester);
    await tester.tap(find.text('Ask a-chose'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Which card for a-chose?'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is Icon && w.semanticLabel == 'Chosen'), findsOneWidget);
    expect(find.text('Recommended'), findsOneWidget);
    expect(find.textContaining('Answered by you, Dec 13 at '), findsOneWidget);
    expect(find.textContaining('17 min after it asked'), findsOneWidget);
    // A second tap folds it again.
    await tester.tap(find.text('Ask a-chose'));
    await tester.pump();
    expect(find.text('Which card for a-chose?'), findsNothing);
  });

  testWidgets('none asked: says so, and where they will be', (tester) async {
    await mount(tester, open: false, rows: [_row('work', to: 'impl@conveyor')]);
    expect(find.text("lead hasn't asked you anything yet"), findsOneWidget);
    expect(find.text('When it sends you a question, the question and your answer stay here.'), findsOneWidget);
  });

  testWidgets("the computer can't be reached: says which, with Retry; the open asks stay", (tester) async {
    queueDown = true;
    await mount(tester);
    expect(find.textContaining("Can't reach ${homelab.name}."), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Retry'), findsOneWidget);
    expect(find.byType(CoreAskCard), findsOneWidget);
    queueDown = false;
    await tester.tap(find.widgetWithText(TextButton, 'Retry'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.textContaining("Can't reach"), findsNothing);
    expect(find.text('Answered and closed, 3'), findsOneWidget);
  });

  testWidgets('past 50: the newest 50, then Show older brings 50 more', (tester) async {
    await mount(tester, open: false, rows: [
      for (var i = 0; i < 70; i++)
        _row('old-$i', answers: {'card': 'skip'}, at: DateTime.utc(2026, 12, 13).subtract(Duration(hours: i)).toIso8601String())
    ]);
    expect(find.text('Answered and closed, 70'), findsOneWidget);
    expect(find.text('Ask old-49'), findsOneWidget);
    expect(find.text('Ask old-50'), findsNothing);
    await tester.tap(find.text('Show older'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Ask old-69'), findsOneWidget);
    expect(find.text('Show older'), findsNothing);
  });

  testWidgets('an idle agent with an open ask: Needs you, and the waiting line under its header', (tester) async {
    await mount(tester, child: QuestionsWaitingLine(seat: seat));
    expect(seat.state, isNot(SeatState.needsYou), reason: 'its session is not at a prompt');
    expect(seatStatusOf(seat, fleet.feedFor(homelab)), Status.needsYou);
    expect(find.text('1 question waiting for you'), findsOneWidget);
    expect(find.text('Answer'), findsOneWidget);
  });

  testWidgets('no open ask: no line, and the status is the session\'s own', (tester) async {
    await mount(tester, open: false, child: QuestionsWaitingLine(seat: seat));
    expect(seatStatusOf(seat, fleet.feedFor(homelab)), Status.of(seat.state));
    expect(find.textContaining('waiting for you'), findsNothing);
  });

  testWidgets('spoken: the folded row says its state, age in words, what was chosen, and collapsed or expanded', (tester) async {
    final semantics = tester.ensureSemantics();
    await mount(tester); // the fixture pins the clock: the ages are in words, whatever they are
    expect(find.bySemanticsLabel(RegExp(r'^Ask a-chose, answered, \d+ hours ago, you chose Use the sandbox key, collapsed$')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^Ask a-withdrawn, withdrawn, \d+ days? ago, Withdrawn before an answer, collapsed$')), findsOneWidget);
    await tester.tap(find.text('Ask a-chose'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.bySemanticsLabel(RegExp(r'^Ask a-chose, answered, .*, expanded\b')), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('spoken: the tab says how many and how many wait; the status mark says the questions', (tester) async {
    expect(questionsSpoken(25, 1), 'Questions, 25, 1 waiting for you');
    expect(questionsSpoken(3, 0), 'Questions, 3');
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: const [Tokens.light]),
        home: Scaffold(
            body: TabStrip<int>(
                values: const [0, 1], labels: const ['Info', 'Questions 25'], spoken: [null, questionsSpoken(25, 1)], selected: 0, onChanged: (_) {}))));
    expect(find.bySemanticsLabel('Questions, 25, 1 waiting for you'), findsOneWidget);
    semantics.dispose();

    await mount(tester, child: QuestionsWaitingLine(seat: seat)); // a listener, so the feed reads
    expect(asksSpoken(seat, fleet.feedFor(homelab)), 'Waiting for you, 1 question');
  });

  testWidgets('answered here: the card folds away at once, and the history reads again', (tester) async {
    await mount(tester);
    var reads = 0;
    SeatAsks.of(homelab, lead).addListener(() => reads++);
    expect(find.byType(CoreAskCard), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Use the sandbox key'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(CoreAskCard), findsNothing, reason: 'it left, without waiting for the feed');
    expect(reads, greaterThan(0), reason: 'the history read again, so the answer appears there');
  });

  testWidgets("an open ask to someone else: under 'Waiting for <person>', read-only with its question, never a blank tab",
      (tester) async {
    await mount(tester, open: false, rows: [_row('other-1', state: 'pending', to: 'human@kernel')]);
    expect(find.text('Waiting for you'), findsNothing, reason: "it isn't in this person's Needs you");
    expect(find.text('Waiting for human'), findsOneWidget);
    expect(find.text('Which card for other-1?'), findsOneWidget);
    expect(find.text('Only human can answer it.'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Use the sandbox key'), findsNothing, reason: 'no answer buttons');
    expect(find.text('· Use the sandbox key'), findsOneWidget, reason: 'its options listed');
    expect(find.byWidgetPredicate((w) => w is StatusShape && w.status == Status.needsYou), findsNothing,
        reason: 'amber is only for waiting for you: a plain header');
  });
}
