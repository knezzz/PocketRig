import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/data/host_store.dart';
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/inbox/core_ask_card.dart';
import 'package:pocket_rig/ui/inbox/person_reply.dart';
import 'package:pocket_rig/ui/questions_tab.dart';
import 'package:pocket_rig/ui/status_shape.dart';
import 'package:pocket_rig/ui/tab_strip.dart';
import 'package:pocket_rig/ui/theme.dart' show Tokens;

import 'package:pocket_rig/ui/common.dart' show debugClock;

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
        String to = 'person@external',
        String? intent,
        Map<String, Object?> answers = const {},
        List<String> tags = const [],
        String at = '2026-12-13T18:45:00.000Z'}) =>
    {
      'qitemId': id,
      'state': state,
      'sourceSession': lead,
      'destinationSession': to,
      'humanIntent': intent,
      'tags': tags,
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
      'recipient': 'person@external',
      'answer': {'verb': 'answer', 'actorSession': 'person@external'},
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
      'askedPerson': 'person@external',
      'body': 'Release 2.4',
      'decisionRevision': 'r1',
      'episodeKey': 'e1',
      'questions': [_q('card', 'Ship 2.4 today?')],
      'humanAnswers': {},
      'answer': {'job': 'human-answer', 'forms': ['option', 'typed-reply']},
    };

String _hm(String iso) {
  final t = DateTime.parse(iso).toLocal();
  return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

void main() {
  late List<Map<String, Object?>> sent;
  late HostStore store;
  var queueDown = false;
  var coreDown = false;
  var attentionDown = false;
  var psDown = false;
  Completer<void>? detailGate;
  Completer<void>? coreGate;
  final wrote = <String>[];
  var plainReplied = false;
  var zReads = 0;
  Completer<void>? zGate;
  var zAnswers = <Map<String, Object?>>[];

  /// The panel (or [child]) for [seat] on homelab, with [open] asks in the feed and [rows] the lead sent.
  Future<void> mount(WidgetTester tester, {bool open = true, List<Map<String, Object?>>? rows, Widget? child, List<Map<String, Object?>> more = const [], double height = 8000, String? focus}) async {
    tester.view.physicalSize = Size(390, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    store = await installFakes();
    debugClock = DateTime.utc(2026, 12, 14); // the rows' dates are fixed, so "now" is too: ages read the same on any day
    SeatAsks.reset();
    resetQuestionsScroll();
    resetRepliedNow();
    wrote.clear();
    plainReplied = false;
    extraAttention = [if (open) _feedItem, ...more];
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
          if (req.method == 'POST' && (p == '/api/queue/create' || p == '/api/mission-control/action')) {
            wrote.add(p);
            return http.Response('{}', 200);
          }
          if (p == '/api/apps/v1/requests/plain-1') {
            // What the daemon answers for a plain ask: a code, no body, no asker.
            return http.Response(jsonEncode({'requestId': 'plain-1', 'answer': null, 'unsupportedReason': 'unsupported_request_kind', 'links': {}}), 200);
          }
          if (p == '/api/queue/z-closed') {
            zReads++;
            await zGate?.future;
            return http.Response(jsonEncode({'qitemId': 'z-closed', 'answers': zAnswers}), 200);
          }
          if (p == '/api/queue/plain-1') {
            return http.Response(
                jsonEncode({
                  'qitemId': 'plain-1',
                  'summary': 'TEST, ignore: QA reply-everywhere',
                  'body': [for (var i = 1; i <= 50; i++) 'line $i of the ask'].join('\n'),
                  'evidenceRef': '/tmp/qa-evidence.md',
                  'answers': plainReplied ? [{'by': 'human@host', 'at': '2026-12-14T09:30:00.000Z', 'text': 'Ship it, thanks'}] : [],
                }),
                200);
          }
          if (p == '/api/queue/up-1') {
            return http.Response(jsonEncode({'qitemId': 'up-1', 'body': [for (var i = 1; i <= 60; i++) 'line $i of the update'].join('\n'), 'summary': 'Status of 2.4'}), 200);
          }
          if (p == '/api/queue/a-chose') {
            return http.Response(
                jsonEncode({
                  ..._row('a-chose'),
                  'answers': [
                    {'by': 'person@external', 'at': '2026-12-13T19:02:00.000Z', 'text': 'Use the sandbox key'}
                  ]
                }),
                200);
          }
          if (req.method == 'POST' && p.startsWith('/api/apps/v1/answers/')) {
            return http.Response('{"submission":{"state":"committed","outcome":"answered"}}', 200);
          }
          if (p == '/api/apps/v1/capabilities') return http.Response('{"contract":"openrig.core-app","version":1}', 200);
          if (p == '/api/gateway/participants') {
            return http.Response('{"participants":[{"id":"p","address":"person@external"}],"default":{"id":"p"}}', 200);
          }
          if (p == '/api/apps/v1/credentials') return http.Response('{"credentialId":"c1","token":"orapp_x"}', 201);
          if ((p == '/api/ps' || p == '/healthz') && psDown) return http.Response('{"error":"down"}', 503); // the host is down: nothing answers
          if (p.startsWith('/api/queue/a-')) await detailGate?.future;
          if (p == '/api/attention' && attentionDown) return http.Response('{"error":"down"}', 503);
          if (p == '/api/apps/v1/needs-me' || p.startsWith('/api/apps/v1/requests/')) {
            await coreGate?.future;
            if (coreDown) return http.Response('{"error":"down"}', 503);
          }
          if (p == '/api/apps/v1/needs-me') return http.Response(jsonEncode({'requests': extraAttention.any((a) => a['id'] == 'queue:open-1') ? [_request] : []}), 200);
          final copy = http.Request(req.method, req.url)
            ..headers.addAll(req.headers)
            ..bodyBytes = req.bodyBytes;
          return http.Response.fromStream(await fakeDaemon(h).send(copy));
        }),
        eventSource: ({rigId, replay, lastEventId}) => const Stream.empty());
    addTearDown(() {
      OpenRigClient.factory = inner;
      queueDown = false;
      coreDown = false;
      attentionDown = false;
      psDown = false;
      detailGate = null;
      coreGate = null;
      zReads = 0;
      zGate = null;
      zAnswers = [];
    });
    AppScope.resetClients();
    fleet.sync(store.hosts);
    await tester.pumpWidget(MaterialApp(
        home: phone(
            store,
            Builder(
                builder: (context) => Scaffold(
                    body: child ?? QuestionsPanel(host: homelab, seat: seat, feed: fleet.feedFor(homelab), focus: focus))))));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('an open ask has the Needs you reply box under it; an update shows whole (60 lines) with its box and Dismiss, and a reply folds it away at once',
      (tester) async {
    await mount(tester, more: [
      {'id': 'queue-update:up-1', 'kind': 'update', 'asker': lead, 'recipient': 'person@external', 'summary': 'Status of 2.4', 'at': '2026-12-13T19:40:00.000Z'},
    ]);
    expect(find.byType(PersonReplyBox), findsNWidgets(2), reason: 'the ask and the update');
    expect(find.text('Updates for you'), findsOneWidget);
    expect(find.textContaining('line 60 of the update', findRichText: true), findsOneWidget, reason: 'the whole body, nothing cut');
    expect(find.text('Dismiss'), findsNWidgets(2), reason: 'the ask and the update each have one');
    expect(openUpdatesOf(fleet.feedFor(homelab), seat), hasLength(1));
    await tester.enterText(find.descendant(of: find.byType(PersonReplyBox).last, matching: find.byType(TextField)), 'Thanks');
    await tester.pump();
    await tester.ensureVisible(find.text('Send').last);
    await tester.tap(find.text('Send').last);
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Replied · '), findsWidgets);
    expect(wrote, ['/api/queue/create', '/api/mission-control/action'], reason: 'the sender gets a row, the update closes: the same path as Needs you');
    resetRepliedNow();
  });

  testWidgets("a runner's permission ask gets no reply box (it is approved or denied)", (tester) async {
    await mount(tester, rows: [_row('open-1', state: 'pending', tags: ['runner-permission'], at: '2026-12-13T19:30:00.000Z')]);
    expect(find.byType(CoreAskCard), findsOneWidget);
    expect(find.byType(PersonReplyBox), findsNothing);
  });

  testWidgets("a plain ask (the Core app has no content for it): its whole text and evidence from the queue row, never the daemon's code; after a reply the closed row says what was replied", (tester) async {
    Map<String, Object?> row(String state) => {
          'qitemId': 'plain-1',
          'state': state,
          'sourceSession': lead,
          'destinationSession': 'person@external',
          'humanIntent': null,
          'summary': 'TEST, ignore: QA reply-everywhere',
          'body': 'line 1 of the ask',
          'tags': ['test'],
          'tsCreated': '2026-12-14T09:00:00.000Z',
          'tsUpdated': '2026-12-14T09:00:00.000Z',
          'humanQuestions': null,
          'humanAnswers': null,
        };
    await mount(tester, open: false, rows: [row('pending')], more: [
      {'id': 'queue:plain-1', 'kind': 'action', 'recipient': 'person@external', 'answer': {'verb': 'approve'}, 'asker': lead, 'summary': 'TEST, ignore: QA reply-everywhere', 'at': '2026-12-14T09:00:00.000Z', 'revision': 'r1'},
    ]);
    expect(find.textContaining('unsupported_request_kind'), findsNothing);
    expect(find.byType(CoreAskCard), findsNothing);
    expect(find.textContaining('line 50 of the ask', findRichText: true), findsOneWidget, reason: 'the whole body');
    expect(find.text('Evidence: /tmp/qa-evidence.md'), findsOneWidget);
    expect(find.text('lead asks'), findsOneWidget);
    expect(find.byType(PersonReplyBox), findsOneWidget);
    // The reply: the daemon closes the row and records the words as an answer row, nothing on the row itself.
    await tester.enterText(find.byType(TextField), 'Ship it, thanks');
    await tester.pump();
    sent[0] = row('done');
    plainReplied = true;
    await tester.tap(find.text('Send'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(PersonReplyBox), findsNothing);
    expect(find.textContaining('No answer recorded'), findsNothing);
    expect(find.textContaining('Replied · '), findsWidgets);
    expect(find.textContaining('Ship it, thanks'), findsWidgets);
  });

  Map<String, Object?> plainRow() => {
        'qitemId': 'plain-1',
        'state': 'pending',
        'sourceSession': lead,
        'destinationSession': 'person@external',
        'humanIntent': null,
        'summary': 'TEST, ignore: QA reply-everywhere',
        'body': 'line 1 of the ask',
        'tags': ['test'],
        'tsCreated': '2026-12-14T09:00:00.000Z',
        'tsUpdated': '2026-12-14T09:00:00.000Z',
        'humanQuestions': null,
        'humanAnswers': null,
      };
  const plainFeed = {'id': 'queue:plain-1', 'kind': 'action', 'recipient': 'person@external', 'answer': {'verb': 'approve'}, 'asker': lead, 'summary': 'TEST, ignore: QA reply-everywhere', 'at': '2026-12-14T09:00:00.000Z', 'revision': 'r1'};

  testWidgets("Answer opens the tab at that ask's reply field, focused and on screen, though the card is 50 lines long", (tester) async {
    await mount(tester, open: false, rows: [plainRow()], more: [plainFeed], focus: 'plain-1', height: 700);
    await tester.pump(const Duration(milliseconds: 500));
    final field = find.descendant(of: find.byType(PersonReplyBox), matching: find.byType(TextField));
    final top = tester.getTopLeft(field).dy;
    expect(top >= 0 && top < 700, isTrue, reason: 'the field is inside the 700 px view, not below the fold (at $top)');
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
  });

  testWidgets("the Work card's Answer pushes the agent's page told not to autofocus: the tab's one focus request stands", (tester) async {
    var pushed = false;
    const quiet = true;
    await mount(tester, open: false, rows: [plainRow()], more: [plainFeed], height: 700, child: Builder(builder: (context) {
      if (!pushed) {
        pushed = true;
        WidgetsBinding.instance.addPostFrameCallback((_) => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => Scaffold(
                body: Column(children: [
              // The agent page's own field (the terminal) takes the focus when its route has arrived, unless it is told it was opened
              // for an ask: the push passes quiet (TerminalScreen/ChatScreen.quiet), so it doesn't autofocus.
              const _Stealer(autofocus: !quiet),
              Expanded(child: QuestionsPanel(host: homelab, seat: seat, feed: fleet.feedFor(homelab), focus: 'plain-1')),
            ])))));
      }
      return const SizedBox();
    }));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final field = find.descendant(of: find.byType(PersonReplyBox), matching: find.byType(TextField));
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
  });

  testWidgets('a rebuild (the feed refreshing, the host redrawing) leaves the list where the person scrolled it', (tester) async {
    await mount(tester, open: false, rows: [plainRow()], more: [plainFeed], height: 700);
    final list = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
    tester.state<ScrollableState>(list).position.jumpTo(300);
    await tester.pump();
    expect(tester.state<ScrollableState>(list).position.pixels, 300);
    await fleet.feedFor(homelab).refresh();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tester.state<ScrollableState>(find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first).position.pixels, 300);
    // The panel redrawn by a parent that streams (a new widget each frame).
    await tester.pumpWidget(MaterialApp(home: phone(store, Scaffold(body: QuestionsPanel(host: homelab, seat: seat, feed: fleet.feedFor(homelab))))));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tester.state<ScrollableState>(find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first).position.pixels, 300);
  });

  testWidgets('closed asks with a reply row: the tab draws first and the replies fill in; a miss is kept, not read again; the newest reply shows', (tester) async {
    zGate = Completer<void>();
    zAnswers = [
      {'by': 'human@host', 'at': '2026-12-14T09:30:00.000Z', 'text': 'first words'},
      {'by': 'human@host', 'at': '2026-12-14T09:45:00.000Z', 'text': 'newest words'},
    ];
    final closedRow = {
      'qitemId': 'z-closed',
      'state': 'done',
      'sourceSession': lead,
      'destinationSession': 'person@external',
      'humanIntent': null,
      'summary': 'Plain closed ask',
      'body': 'x',
      'tsCreated': '2026-12-14T09:00:00.000Z',
      'tsUpdated': '2026-12-14T09:50:00.000Z',
      'humanQuestions': null,
      'humanAnswers': null,
    };
    await mount(tester, open: false, rows: [closedRow]);
    expect(find.text('Plain closed ask'), findsOneWidget, reason: 'drawn while the reply read is still out');
    expect(find.textContaining('No answer recorded'), findsOneWidget);
    zGate!.complete();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Replied · ${_hm('2026-12-14T09:45:00.000Z')} · newest words'), findsOneWidget);
    // Another load: the ask that was read is not read again.
    await SeatAsks.of(homelab, lead).load();
    await tester.pump(const Duration(milliseconds: 200));
    expect(zReads, 1);
    // A read that found no reply is kept as a miss too.
    SeatAsks.reset();
    zAnswers = [];
    zReads = 0;
    final asks = SeatAsks.of(homelab, lead);
    await asks.load();
    await tester.pump(const Duration(milliseconds: 200));
    await asks.load();
    await tester.pump(const Duration(milliseconds: 200));
    expect(zReads, 1, reason: 'a miss is not read again');
    expect(asks.replies.containsKey('z-closed') && asks.replies['z-closed'] == null, isTrue);
  });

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
    // Who answered is named only once the detail read says: a seat or another app user can fill the answers too.
    expect(find.text('Chose Use the sandbox key'), findsOneWidget);
    expect(find.text('Replied: "maxRetries, default 3"'), findsOneWidget);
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
    expect(statusOf(seat, fleet.feedFor(homelab)), Status.needsYou);
    expect(find.text('1 question waiting for you'), findsOneWidget);
    expect(find.text('Answer'), findsOneWidget);
  });

  testWidgets('no open ask: no line, and the status is the session\'s own', (tester) async {
    await mount(tester, open: false, child: QuestionsWaitingLine(seat: seat));
    expect(statusOf(seat, fleet.feedFor(homelab)), Status.of(seat.state));
    expect(find.textContaining('waiting for you'), findsNothing);
  });

  testWidgets('spoken: the folded row says its state, age in words, what was chosen, and collapsed or expanded', (tester) async {
    final semantics = tester.ensureSemantics();
    await mount(tester); // the fixture pins the clock: the ages are in words, whatever they are
    expect(find.bySemanticsLabel(RegExp(r'^Ask a-chose, answered, \d+ hours ago, Chose Use the sandbox key, collapsed$')), findsOneWidget);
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

  testWidgets('nothing changes after it shows: Loading until the Core read lands, then the answerable card at once',
      (tester) async {
    coreGate = Completer();
    await mount(tester);
    expect(find.text('Loading questions…'), findsOneWidget);
    expect(find.byType(CoreAskCard), findsNothing, reason: 'no read-only card that turns answerable later');
    expect(find.text('Answered and closed, 3'), findsNothing);
    coreGate!.complete();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Loading questions…'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Use the sandbox key'), findsOneWidget);
    expect(find.text('Answered and closed, 3'), findsOneWidget);
  });

  testWidgets("the Core read fails: says so with Retry, the card read-only; Retry brings the buttons", (tester) async {
    coreDown = true;
    await mount(tester);
    expect(find.text('Loading questions…'), findsNothing);
    expect(find.text("Questions can't be answered here right now"), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Use the sandbox key'), findsNothing);
    coreDown = false;
    await tester.tap(find.widgetWithText(TextButton, 'Retry'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text("Questions can't be answered here right now"), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Use the sandbox key'), findsOneWidget);
  });

  testWidgets("answered elsewhere: once the feed drops this person's ask, it never shows as someone else's", (tester) async {
    await mount(tester);
    expect(find.text('Waiting for you'), findsOneWidget);
    // Answered on another device: the feed drops it; the queue's read still has it open until it reads again.
    extraAttention = [];
    queueDown = true; // the reread fails, so the stale open row stays
    await fleet.feedFor(homelab).refresh();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(SeatAsks.of(homelab, lead).open.map((a) => a.id), contains('open-1'));
    expect(find.textContaining('Waiting for person'), findsNothing);
    expect(find.text('Only person can answer it.'), findsNothing);
  });

  testWidgets('the closed count takes in every closed state the list shows: failed and denied too', (tester) async {
    await mount(tester, open: false, rows: [_row('f', state: 'failed'), _row('d', state: 'denied'), _row('x')]);
    expect(SeatAsks.of(homelab, lead).closedTotal, 3);
    expect(find.text('Answered and closed, 3'), findsOneWidget);
  });

  testWidgets("the feed's read of the asks fails: no open ask drawn as anyone's, and it says so with Retry", (tester) async {
    attentionDown = true;
    await mount(tester, open: false, rows: [_row('open-1', state: 'pending'), _row('x')]);
    expect(fleet.feedFor(homelab).attentionFailed, isTrue);
    expect(find.textContaining('Waiting for person'), findsNothing, reason: "it may be this person's: the feed couldn't say");
    expect(find.text("Can't tell which questions wait for you: ${homelab.name} didn't answer."), findsOneWidget);
    attentionDown = false;
    await tester.tap(find.widgetWithText(TextButton, 'Retry'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.textContaining("Can't tell which"), findsNothing);
  });

  testWidgets('answered elsewhere while the tab was shut: it reopens on Loading, then the fresh read, never the old one',
      (tester) async {
    await mount(tester, open: false, rows: [_row('other-1', state: 'pending', to: 'human@kernel')]);
    expect(find.text('Waiting for human'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    sent = [_row('other-1', to: 'human@kernel', answers: {'card': 'skip'})];
    SeatAsks.of(homelab, lead).lastRead = DateTime.now().subtract(const Duration(minutes: 1));
    await tester.pumpWidget(MaterialApp(
        home: phone(store, Scaffold(body: QuestionsPanel(host: homelab, seat: seat, feed: fleet.feedFor(homelab))))));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Waiting for human'), findsNothing, reason: 'the old read never shows');
    }
    expect(find.text('Answered and closed, 1'), findsOneWidget);
  });

  testWidgets('a fresh read is not repeated on mount', (tester) async {
    await mount(tester, open: false, rows: [_row('x')]);
    final at = SeatAsks.of(homelab, lead).lastRead;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(
        home: phone(store, Scaffold(body: QuestionsPanel(host: homelab, seat: seat, feed: fleet.feedFor(homelab))))));
    await tester.pump(const Duration(milliseconds: 500));
    expect(SeatAsks.of(homelab, lead).lastRead, at);
  });

  testWidgets("r1's probe: shut the tab, the ask is answered elsewhere, reopen within 30 s: never 'Waiting for person'",
      (tester) async {
    await mount(tester);
    expect(find.text('Waiting for you'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    // Answered on another device: the feed drops it; the queue's reread fails, so the cached row still says open.
    extraAttention = [];
    await fleet.feedFor(homelab).refresh();
    queueDown = true;
    await tester.pumpWidget(MaterialApp(
        home: phone(store, Scaffold(body: QuestionsPanel(host: homelab, seat: seat, feed: fleet.feedFor(homelab))))));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('Waiting for person'), findsNothing);
      expect(find.text('Only person can answer it.'), findsNothing);
    }
    expect(SeatAsks.of(homelab, lead).open.map((a) => a.id), contains('open-1'), reason: 'the stale row is still cached');
  });

  testWidgets("unfolded: who replied and when wait for the detail read; when it fails they stay neutral, never 'you'",
      (tester) async {
    detailGate = Completer();
    await mount(tester);
    await tester.tap(find.text('Ask a-typed'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('replied'), findsNothing, reason: 'held until the detail read answers');
    expect(find.textContaining('Replied'), findsNothing);
    expect(find.textContaining(RegExp(r'^Answered(,| by)')), findsNothing);
    detailGate!.complete(); // a-typed has no detail in the fake: the read fails
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Replied: "maxRetries, default 3"'), findsOneWidget);
    expect(find.textContaining('Answered by'), findsNothing, reason: 'nobody said who');
    expect(find.textContaining(RegExp(r'^Answered, ')), findsOneWidget);
  });

  testWidgets('folded again before the detail lands: its line stays as it was', (tester) async {
    detailGate = Completer();
    await mount(tester);
    await tester.tap(find.text('Ask a-chose'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Ask a-chose'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Chose Use the sandbox key'), findsOneWidget);
    detailGate!.complete(); // the detail says person@external answered
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Chose Use the sandbox key'), findsOneWidget, reason: 'the folded line never takes the detail');
    expect(find.text('You chose Use the sandbox key'), findsNothing);
  });

  testWidgets('an ask that comes in while the tab is open draws once the Core read has it: answerable from the first frame',
      (tester) async {
    await mount(tester, open: false, rows: [_row('open-1', state: 'pending', at: '2026-12-13T19:30:00.000Z')]);
    coreGate = Completer();
    extraAttention = [_feedItem];
    await fleet.feedFor(homelab).refresh();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(CoreAskCard), findsNothing, reason: 'no read-only card first');
    }
    coreGate!.complete();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.widgetWithText(FilledButton, 'Use the sandbox key'), findsOneWidget);
  });

  testWidgets("the feed's whole first read fails (/api/ps): the person's own ask is never listed as waiting for them",
      (tester) async {
    psDown = true;
    await mount(tester, open: false, rows: [_row('open-1', state: 'pending')]);
    expect(fleet.feedFor(homelab).attentionFailed, isTrue);
    expect(find.textContaining('Waiting for person'), findsNothing);
    expect(find.text('Only person can answer it.'), findsNothing);
  });
}

class _Stealer extends StatefulWidget {
  const _Stealer({required this.autofocus});
  final bool autofocus;

  @override
  State<_Stealer> createState() => _StealerState();
}

class _StealerState extends State<_Stealer> {
  final _node = FocusNode();

  @override
  void initState() {
    super.initState();
    if (widget.autofocus) Future<void>.delayed(const Duration(milliseconds: 500), () => mounted ? _node.requestFocus() : null);
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(height: 40, child: TextField(focusNode: _node));
}
