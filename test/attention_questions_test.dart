import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/data/needs_you.dart' show needsYouCount;
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/ui/inbox/core_ask_card.dart';
import 'package:pocket_rig/ui/recent_screen.dart';

import 'package:pocket_rig/ui/needs_you_banner.dart' show inboxRequests;

import 'desktop_test.dart' show pumpDesktop;
import 'golden/fixtures.dart';

// A rig's lead asked the person 25 decisions through the queue (an "answer" ask with questions, no project). The rig row
// counts them; the Inbox must show each one's question, and let it be answered where the host allows it.

const _n = 25;
String _id(int i) => 'qitem-20261211144200-${i.toString().padLeft(4, '0')}';
List<Map<String, Object?>> _questions(int i) => [
      {
        'id': 'go',
        'question': 'Ship bug fix $i?',
        'options': [
          {'id': 'y', 'label': 'Yes', 'recommended': true},
          {'id': 'n', 'label': 'Not yet'}
        ]
      }
    ];

/// As /api/attention has them (rig 0.7.30).
Map<String, Object?> _item(int i) => {
      'id': 'queue:${_id(i)}',
      'kind': 'action',
      'recipient': 'person@external',
      'answer': {'verb': 'answer', 'actorSession': 'person@external'},
      'asker': 'orch-lead@conveyor',
      'humanQuestions': _questions(i),
      'humanAnswers': {},
      'summary': 'Decision $i on the sweep',
      'urgency': 'routine',
      'at': '2026-12-11T14:42:00.000Z',
      'scope': 'instance · project unknown',
      'project': null,
      'revision': 'dr$i',
    };

/// As the Core app job projects it (needs-me, or GET /api/apps/v1/requests/:id).
Map<String, Object?> _request(int i) => {
      'requestId': _id(i),
      'asker': 'orch-lead@conveyor',
      'askedPerson': 'person@external',
      'body': 'Decision $i on the sweep',
      'decisionRevision': 'dr$i',
      'episodeKey': 'ep$i',
      'questions': _questions(i),
      'humanAnswers': {},
      'answer': {'job': 'human-answer', 'forms': ['option', 'typed-reply']},
    };

enum _Core { noPerson, needsMeLists, readById }

void main() {
  final posted = <String>[];
  var inFlight = 0, mostAtOnce = 0;

  /// [person]: who this app answers as on the host (its default person).
  /// [failing]: asks whose read by id fails. [feedQuestions]: whether the feed's items carry their questions.
  Future<HostFeed> mount(WidgetTester tester, _Core core,
      {String person = 'person@external', Set<int> failing = const {}, bool feedQuestions = true}) async {
    posted.clear();
    inFlight = mostAtOnce = 0;
    tester.view.physicalSize = const Size(390, 30000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = await installFakes();
    extraAttention = [
      for (var i = 0; i < _n; i++) feedQuestions ? _item(i) : ({..._item(i)}..remove('humanQuestions')..remove('humanAnswers'))
    ];
    final inner = OpenRigClient.factory;
    OpenRigClient.factory = (h) => OpenRigClient(h,
        httpClient: MockClient((req) async {
          final p = req.url.path;
          if (req.method == 'POST' && p.startsWith('/api/apps/v1/answers/')) {
            posted.add('${(jsonDecode(req.body) as Map)['requestId']}');
            return http.Response('{"submission":{"state":"committed","outcome":"answered"}}', 200);
          }
          if (p == '/api/apps/v1/capabilities') return http.Response('{"contract":"openrig.core-app","version":1}', 200);
          if (p == '/api/gateway/participants') {
            final who = core == _Core.noPerson ? null : person;
            return http.Response(
                jsonEncode({
                  'participants': who == null ? [] : [{'id': 'p', 'address': who}],
                  'default': {'id': who == null ? null : 'p'}
                }),
                200);
          }
          if (p == '/api/apps/v1/credentials') return http.Response('{"credentialId":"c1","token":"orapp_x"}', 201);
          // The asks are on homelab; the other computer has none.
          if (p == '/api/apps/v1/needs-me' && h.id != homelab.id) return http.Response('{"requests":[]}', 200);
          if (p == '/api/apps/v1/needs-me') {
            return http.Response(
                jsonEncode({'requests': core == _Core.needsMeLists ? [for (var i = 0; i < _n; i++) _request(i)] : []}), 200);
          }
          if (p.startsWith('/api/apps/v1/requests/')) {
            final i = List.generate(_n, _id).indexOf(Uri.decodeComponent(p.split('/').last));
            mostAtOnce = ++inFlight > mostAtOnce ? inFlight : mostAtOnce;
            await Future<void>.delayed(const Duration(milliseconds: 50));
            inFlight--;
            if (failing.contains(i)) return http.Response('{"error":"queue unavailable"}', 503);
            return i < 0 ? http.Response('{}', 404) : http.Response(jsonEncode(_request(i)), 200);
          }
          final copy = http.Request(req.method, req.url)
            ..headers.addAll(req.headers)
            ..bodyBytes = req.bodyBytes;
          return http.Response.fromStream(await fakeDaemon(h).send(copy));
        }),
        eventSource: ({rigId, replay, lastEventId}) => const Stream.empty());
    addTearDown(() => OpenRigClient.factory = inner);
    AppScope.resetClients();
    await tester.pumpWidget(MaterialApp(home: phone(store, const RecentScreen())));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    return fleet.feedFor(homelab);
  }

  int page(WidgetTester tester) =>
      int.parse(RegExp(r'Needs you (\d+)').firstMatch(tester.widget<Text>(find.textContaining('Needs you ')).data!)!.group(1)!);

  /// Every ask the count holds is on the page as its question, once, and the counts agree.
  void allShownOnce(WidgetTester tester, HostFeed feed) {
    expect(find.byType(CoreAskCard), findsNWidgets(_n), reason: 'one question card per ask, not two');
    for (var i = 0; i < _n; i++) {
      expect(find.text('Ship bug fix $i?'), findsOneWidget);
    }
    expect(find.textContaining('asked you something', findRichText: true), findsNothing,
        reason: 'no summary-only card that sends the person to an agent whose chat does not hold the question');
    expect(feed.needsYou, feed.needsYouItems.length, reason: 'the asks count once, as the feed lists them');
    expect(page(tester), needsYouCount.value, reason: 'the page and the badge agree');
  }

  Future<void> done(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 40));
  }

  testWidgets('no person registered on the host: each counted ask shows its question and options, read-only, with why', (tester) async {
    final feed = await mount(tester, _Core.noPerson);
    allShownOnce(tester, feed);
    expect(find.text('· Not yet'), findsNWidgets(_n), reason: 'the options are listed');
    expect(find.widgetWithText(OutlinedButton, 'Not yet'), findsNothing, reason: 'nothing here can answer them');
    expect(find.textContaining('needs a person'), findsOneWidget, reason: 'the page says why, and how to fix it');
    await done(tester);
  });

  testWidgets('needs-me lists them too: one card each (not the feed\'s and the app\'s), answerable, counted once', (tester) async {
    final feed = await mount(tester, _Core.needsMeLists);
    allShownOnce(tester, feed);
    expect(find.widgetWithText(OutlinedButton, 'Not yet'), findsNWidgets(_n));
    await done(tester);
  });

  testWidgets('needs-me leaves them out: each is read by its id, answerable, and an answer goes to that request', (tester) async {
    final feed = await mount(tester, _Core.readById);
    allShownOnce(tester, feed);
    expect(find.widgetWithText(OutlinedButton, 'Not yet'), findsNWidgets(_n));
    expect(mostAtOnce, inInclusiveRange(2, 6), reason: 'read together, a few at a time');
    expect(find.textContaining('Asked of'), findsNothing, reason: 'asked of the person this app answers as: nothing to say');
    await tester.tap(find.widgetWithText(FilledButton, 'Yes').first);
    await tester.pump(const Duration(milliseconds: 500));
    expect(posted, hasLength(1));
    expect(List.generate(_n, _id), contains(posted.single));
    await done(tester);
  });

  testWidgets('answering as someone else than the person asked: each card says whom it was asked of', (tester) async {
    await mount(tester, _Core.readById, person: 'sam@external');
    expect(find.text('Asked of person@external'), findsNWidgets(_n));
    expect(find.widgetWithText(OutlinedButton, 'Not yet'), findsNWidgets(_n), reason: 'still answerable, knowingly');
    await done(tester);
  });

  testWidgets('an ask the feed lists without its questions, that needs-me lists: one card and one count', (tester) async {
    final feed = await mount(tester, _Core.needsMeLists, feedQuestions: false);
    allShownOnce(tester, feed);
    await done(tester);
  });

  testWidgets('a read by id that fails: that card says why, read-only, with Retry; the others answer', (tester) async {
    await mount(tester, _Core.readById, failing: {3});
    expect(find.text('Couldn\'t load this question from ${homelab.name}: queue unavailable.'), findsOneWidget);
    expect(find.descendant(of: find.byType(CoreAskCard), matching: find.widgetWithText(TextButton, 'Retry')), findsOneWidget);
    expect(find.text('· Not yet'), findsOneWidget, reason: 'its options are listed, not buttons');
    expect(find.widgetWithText(OutlinedButton, 'Not yet'), findsNWidgets(_n - 1));
    await done(tester);
  });

  testWidgets('the sidebar rig row counts the asks, and tapping its count opens the Inbox, where they are', (tester) async {
    final store = await installFakes();
    extraAttention = [for (var i = 0; i < _n; i++) _item(i)];
    await pumpDesktop(tester, store);
    final count = find.bySemanticsLabel(RegExp(r'^Show the \d+ that need you$'));
    for (var i = 0; i < 10 && count.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final label = tester.getSemantics(count.first).label;
    expect(int.parse(RegExp(r'\d+').firstMatch(label)!.group(0)!), greaterThanOrEqualTo(_n), reason: 'the 25 count on the rig');
    final asked = inboxRequests.value;
    await tester.tap(count.first);
    expect(inboxRequests.value, asked + 1, reason: 'the shell is asked to open the Inbox');
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byType(RecentScreen), findsOneWidget);
    expect(find.text('Ship bug fix 3?'), findsOneWidget, reason: 'the asks the count holds, with their questions');
    await done(tester);
  });
}
