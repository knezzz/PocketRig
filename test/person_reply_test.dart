import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/data/needs_you.dart';
import 'package:pocket_rig/data/person_reply.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/inbox/person_reply.dart';
import 'package:pocket_rig/ui/rig/queue_board.dart' show QueueCardDetail;
import 'package:pocket_rig/ui/rig/rig_chat.dart' show RigChatMessage;
import 'package:pocket_rig/ui/theme.dart';

import 'golden/fixtures.dart';

AttentionItem _item(String kind, {String? verb, String? asker = 'lead@rig'}) => AttentionItem(
    id: kind == 'update' ? 'queue-update:q1' : 'queue:q1', kind: kind, summary: 's', asker: asker, answerVerb: verb, revision: 'r7', recipient: 'me@external');

OpenRigClient _client(List<http.Request> sent, {bool fail = false}) => OpenRigClient(
    Host(id: 'h', name: 'h', address: 'x', sshUser: 'u'),
    httpClient: MockClient((r) async {
      sent.add(r);
      return fail ? http.Response('{"error":"gone"}', 409) : http.Response('{}', 200);
    }));

void main() {
  setUp(resetRepliedNow);

  testWidgets('one reply marks every box for that row answered at once; a dismiss too', (tester) async {
    Widget box(String key, {bool dismiss = false}) => PersonReplyBox(
        key: ValueKey(key), item: _item('update'), send: (t, i, r) async {}, dismiss: dismiss ? () async {} : null);
    await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        home: Scaffold(body: Column(children: [box('a'), box('b')]))));
    await tester.enterText(find.byType(TextField).first, 'Thanks');
    await tester.pump();
    await tester.tap(find.text('Send').first);
    await tester.pump();
    await tester.pump();
    expect(find.descendant(of: find.byType(Column), matching: find.textContaining('Replied · ')), findsNWidgets(2), reason: 'the box that sent and the one that did not');
    expect(find.byType(TextField), findsNothing, reason: 'no place keeps an open box');
    resetRepliedNow();
    await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        home: Scaffold(body: Column(children: [box('c', dismiss: true), box('d')]))));
    await tester.tap(find.text('Dismiss'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Dismissed · '), findsNWidgets(2));
  });

  testWidgets('an ask the daemon offers approve on says the words are not an approval', (tester) async {
    await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        home: Scaffold(body: PersonReplyBox(item: _item('action', verb: 'approve'), send: (t, i, r) async {}))));
    expect(find.text('Your words go to lead, which decides what to do. They are not an approval.'), findsOneWidget);
  });

  test('kinds: asks answer, parked rows resolve, updates reply to the sender, permission asks have no box', () {
    expect(replyKind(_item('action', verb: 'answer')), 'answer');
    expect(replyKind(_item('action', verb: 'resolve')), 'resolve');
    expect(replyKind(_item('update')), 'update');
    expect(replyKind(_item('action', verb: 'approve')), 'answer', reason: 'a plain ask with no questions: proved live, the daemon\'s answer verb takes words on it');
    expect(replyKind(_item('action')), isNull);
  });

  test('an ask is answered through mission-control with the revision, as the person', () async {
    final sent = <http.Request>[];
    await replyToPerson(_client(sent), _item('action', verb: 'answer'), 'Yes', 'op1', revision: 'r7');
    final b = jsonDecode(sent.single.body) as Map;
    expect(sent.single.url.path, '/api/mission-control/action');
    expect([b['verb'], b['qitemId'], b['actorSession'], b['authority'], b['decision'], b['expectedRevision']],
        ['answer', 'q1', 'me@external', 'primary-user', 'Yes', 'r7']);
  });

  test('an update gets a new row to its sender, then is dismissed', () async {
    final sent = <http.Request>[];
    await replyToPerson(_client(sent), _item('update'), 'Thanks', 'op2');
    expect(sent.map((r) => r.url.path), ['/api/queue/create', '/api/mission-control/action']);
    final c = jsonDecode(sent[0].body) as Map;
    expect([c['qitemId'], c['destinationSession'], c['sourceSession']], ['op2', 'lead@rig', 'me@external']);
    expect((jsonDecode(sent[1].body) as Map)['verb'], 'dismiss');
  });

  test('health, proof and workflow records are not rows to answer; an open update is', () {
    final got = needsYouList(const [], const [], [
      AttentionItem(id: 'health:1', kind: 'health', summary: 'h'),
      AttentionItem(id: 'workflow:1', kind: 'workflow', summary: 'w'),
      _item('update'),
      _item('action', verb: 'answer'),
    ]).map((i) => i.action!.id).toList();
    expect(got, ['queue-update:q1', 'queue:q1']);
  });

  testWidgets('a failed send keeps the text and says so; a good one shows Replied', (tester) async {
    var fail = true;
    var sentCount = 0;
    await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        home: Scaffold(
            body: PersonReplyBox(
                item: _item('action', verb: 'answer'),
                onSent: () => sentCount++,
                send: (t, id, rev) async {
                  if (fail) throw OpenRigException('The row is already closed.');
                }))));
    await tester.enterText(find.byType(TextField), 'Go ahead');
    await tester.pump();
    await tester.tap(find.text('Send'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Not sent: The row is already closed.'), findsOneWidget);
    expect(find.text('Go ahead'), findsOneWidget, reason: 'text kept');
    expect(sentCount, 0);
    fail = false;
    await tester.tap(find.text('Send'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Replied'), findsWidgets, reason: 'on the card and in the toast');
    expect(find.textContaining('Go ahead'), findsWidgets);
    expect(sentCount, 1);
  });

  testWidgets('the revision is taken at the first keystroke; changed words get a new operation id; a 409 says it changed', (tester) async {
    final seen = <(String, String?, String)>[];
    var item = _item('action', verb: 'answer');
    await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        home: Scaffold(
            body: StatefulBuilder(
                builder: (context, setState) => PersonReplyBox(
                    item: item,
                    send: (t, id, rev) async {
                      seen.add((t, rev, id));
                      throw OpenRigException('conflict', status: 409);
                    })))));
    await tester.enterText(find.byType(TextField), 'one');
    await tester.pump();
    await tester.tap(find.text('Send'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('changed since you began typing'), findsOneWidget);
    await tester.tap(find.text('Send'));
    await tester.pump();
    await tester.pump();
    expect(seen[1].$3, seen[0].$3, reason: 'same words, same operation');
    await tester.enterText(find.byType(TextField), 'two');
    await tester.pump();
    await tester.tap(find.text('Send'));
    await tester.pump();
    await tester.pump();
    expect(seen[2].$3, isNot(seen[0].$3), reason: 'new words, new operation');
    expect(seen.map((s) => s.$2), everyElement('r7'));
  });

  testWidgets('after a send that may have gone through the field is locked and Try again sends the same words, same operation id', (tester) async {
    final ids = <String>[];
    await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        home: Scaffold(
            body: PersonReplyBox(
                item: _item('update'),
                send: (t, id, rev) async {
                  ids.add(id);
                  throw OpenRigException('timed out', maybeSent: true);
                }))));
    await tester.enterText(find.byType(TextField), 'one');
    await tester.pump();
    await tester.tap(find.text('Send'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Not confirmed; Try again sends the same words'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isTrue, reason: 'locked to the words that may have gone');
    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump();
    expect(ids, hasLength(2));
    expect(ids[1], ids[0]);
  });

  testWidgets('the Work card box: the feed\'s own item gives the box, none or a runner permission row gives the line', (tester) async {
    final store = await installFakes();
    final feed = fleet.feedFor(homelab);
    QueueItem q(String id, {List<String> tags = const []}) =>
        QueueItem(id: id, summary: 's', state: 'pending', sourceSession: 'lead@rig', destinationSession: 'me@external', tags: tags);
    feed.attention = [
      AttentionItem(id: 'queue:ask', kind: 'action', summary: 's', asker: 'lead@rig', answerVerb: 'answer', revision: 'r1', recipient: 'me@external'),
      AttentionItem(id: 'queue:perm', kind: 'action', summary: 's', asker: 'lead@rig', answerVerb: 'approve', revision: 'r1'),
    ];
    Widget? box(BuildContext c, String id) => personReplyBoxFor(c, q(id));
    late BuildContext ctx;
    await tester.pumpWidget(AppScope(
        store: store,
        child: MaterialApp(home: Builder(builder: (c) {
          ctx = c;
          return const SizedBox();
        }))));
    expect(box(ctx, 'ask'), isA<PersonReplyBox>());
    expect((personReplyBoxFor(ctx, q('perm', tags: const ['runner-permission'])) as Text).data, 'Reply from Needs you');
    expect((box(ctx, 'unlisted') as Text).data, 'Reply from Needs you');
    expect(personReplyBoxFor(ctx, QueueItem(id: 'x', summary: 's', state: 'done', destinationSession: 'me@external')), isNull, reason: 'closed');
    expect(personReplyBoxFor(ctx, QueueItem(id: 'x', summary: 's', state: 'pending', destinationSession: 'lead@rig')), isNull, reason: 'not to the person');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the chat stream and the card from a chip or the Info tab: an open row for the person has the same box, a closed one none', (tester) async {
    final store = await installFakes();
    fleet.feedFor(homelab).attention = [
      AttentionItem(id: 'queue:ask', kind: 'action', summary: 's', asker: 'lead@rig', answerVerb: 'answer', revision: 'r1', recipient: 'me@external'),
    ];
    tester.view.physicalSize = const Size(320, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    QueueItem q(String state) => QueueItem(id: 'ask', summary: 'Which key?', body: [for (var i = 1; i <= 50; i++) 'line $i'].join('\n'), state: state, sourceSession: 'lead@rig', destinationSession: 'me@external');
    Future<void> show(Widget w) async {
      resetRepliedNow();
      await tester.pumpWidget(AppScope(store: store, child: MaterialApp(theme: buildTheme(Tokens.light, Brightness.light), home: Scaffold(body: w))));
      await tester.pump();
    }

    await show(RigChatMessage(item: q('pending'), onTap: () {}));
    expect(find.byType(PersonReplyBox), findsOneWidget, reason: 'the stream');
    await show(RigChatMessage(item: q('done'), onTap: () {}));
    expect(find.byType(PersonReplyBox), findsNothing);
    await show(QueueCardDetail(q: q('pending'), byId: const {}, actions: const SizedBox(), onAnswer: () {}, onShow: (_) {}));
    await tester.dragUntilVisible(find.byType(PersonReplyBox), find.byType(ListView).first, const Offset(0, -300));
    expect(find.byType(PersonReplyBox), findsOneWidget, reason: 'the card, under the whole body');
    expect(find.textContaining('line 50', findRichText: true), findsOneWidget, reason: 'the whole body, nothing cut');
  });
}
