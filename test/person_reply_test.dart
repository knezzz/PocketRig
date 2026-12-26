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

  test('health, proof and workflow records are not rows to answer; an open update is not either (an FYI), and a missed scheduled call stays out', () {
    final got = needsYouList(const [], const [], [
      AttentionItem(id: 'health:1', kind: 'health', summary: 'h'),
      AttentionItem(id: 'workflow:1', kind: 'workflow', summary: 'w'),
      _item('update'),
      AttentionItem(id: 'queue:qitem-watchdog-missed-1', kind: 'action', summary: "A scheduled reminder for lead didn't reach it", answerVerb: 'answer'),
      _item('action', verb: 'answer'),
    ]).map((i) => i.action!.id).toList();
    expect(got, ['queue:q1']);
  });

  test("the daemon's 'human-answer' notice is not an ask: it is listed with the updates, never counted", () {
    final notice = AttentionItem(
        id: 'queue:qitem-human-answer-0001', kind: 'action', summary: "Someone answered an ask: Checked on qitem-x: its owner couldn't be woken", asker: 'human@host', answerVerb: 'approve', revision: 'r1');
    expect(isNotice(notice), isTrue);
    expect(needsYouList(const [], const [], [notice]), isEmpty);
    expect(updatesList(const [], [notice]).map((i) => i.action!.id), ['queue:qitem-human-answer-0001']);
  });

  testWidgets('a notice has no reply field, and Dismiss closes its row; an ask has its reply box and its own Dismiss', (tester) async {
    final sent = <http.Request>[];
    await installFakes();
    final feed = fleet.feedFor(homelab);
    final notice = AttentionItem(id: 'queue:qitem-human-answer-0001', kind: 'action', summary: 'n', asker: 'human@host', answerVerb: 'approve', revision: 'r1', recipient: 'me@external');
    final ask = _item('action', verb: 'answer');
    await tester.pumpWidget(MaterialApp(theme: ThemeData(extensions: const [Tokens.dark]), home: Scaffold(body: Column(children: [
      personReplyBoxOn(feed, _client(sent), notice)!,
      personReplyBoxOn(feed, _client(sent), ask)!,
    ]))));
    expect(find.text('Dismiss'), findsNWidgets(2), reason: 'the notice and the ask');
    expect(find.byType(TextField), findsOneWidget, reason: 'the notice has no reply field');
    await tester.tap(find.text('Dismiss').first);
    await tester.pump();
    final b = jsonDecode(sent.last.body) as Map;
    expect([sent.last.url.path, b['verb'], b['qitemId']], ['/api/mission-control/action', 'approve', 'qitem-human-answer-0001']);
  });

  test('the verb that closes a row is the one the daemon allows for its kind', () {
    expect(dismissVerb(_item('update')), 'dismiss');
    expect(dismissVerb(AttentionItem(id: 'queue:qitem-human-answer-1', kind: 'action', summary: 's')), 'approve');
    expect(dismissVerb(AttentionItem(id: 'queue:qitem-watchdog-missed-1', kind: 'action', summary: 's')), 'approve');
    expect(dismissVerb(_item('action', verb: 'answer')), 'drop', reason: 'an ask is canceled, and the agent told');
    expect(dismissVerb(_item('action', verb: 'resolve')), isNull, reason: 'a seat\'s own blocked task parked on the person: drop would cancel the task');
    expect(dismissVerb(_item('action', verb: 'approve')), isNull);
    expect(dismissVerb(_item('action')), isNull, reason: 'a row with no answer verb has no reply and no Dismiss');
  });

  testWidgets("RowDismiss sends the row's verb and the primary-user authority; a refusal shows the daemon's words", (tester) async {
    final sent = <http.Request>[];
    final api = OpenRigClient(Host(id: 'h', name: 'h', address: 'x', sshUser: 'u'), httpClient: MockClient((r) async {
      sent.add(r);
      return http.Response('{"error":"not_an_update","message":"qitem q1 isn\'t an informational update addressed to a person; nothing was written."}', 400);
    }));
    await installFakes();
    final feed = fleet.feedFor(homelab);
    final item = AttentionItem(id: 'queue:qitem-human-answer-q1', kind: 'action', summary: 's', asker: 'human@host', answerVerb: 'approve', revision: 'r9', recipient: 'me@external');
    await tester.pumpWidget(MaterialApp(theme: ThemeData(extensions: const [Tokens.dark]), home: Scaffold(body: RowDismiss(feed: feed, api: api, item: item))));
    await tester.tap(find.text('Dismiss'));
    await tester.pump();
    await tester.pump();
    final b = jsonDecode(sent.first.body) as Map;
    expect([b['verb'], b['qitemId'], b['actorSession'], b['authority'], b['expectedRevision']], ['approve', 'qitem-human-answer-q1', 'me@external', 'primary-user', 'r9']);
    expect(find.textContaining("nothing was written"), findsOneWidget, reason: "the daemon's refusal is shown");
  });

  testWidgets('Dismiss on an ask drops it, then types one line to the asking agent; a failed send still leaves it dropped and says so', (tester) async {
    final sent = <http.Request>[];
    var failSend = false;
    final api = OpenRigClient(Host(id: 'h', name: 'h', address: 'x', sshUser: 'u'), httpClient: MockClient((r) async {
      sent.add(r);
      if (r.method == 'GET') return http.Response('{"qitemId":"q1","state":"pending","tags":[]}', 200);
      return r.url.path == '/api/transport/send' && failSend ? http.Response('{"error":"no pane"}', 500) : http.Response('{"ok":true}', 200);
    }));
    await installFakes();
    final feed = fleet.feedFor(homelab);
    final item = AttentionItem(id: 'queue:q1', kind: 'action', summary: 'Which colour for the header?', asker: 'lead@rig', answerVerb: 'answer', revision: 'r7', recipient: 'me@external');
    await tester.pumpWidget(MaterialApp(theme: ThemeData(extensions: const [Tokens.dark]), home: Scaffold(body: RowDismiss(feed: feed, api: api, item: item))));
    await tester.tap(find.text('Dismiss'));
    await tester.pump();
    await tester.pump();
    final posts = sent.where((r) => r.method == 'POST').toList();
    expect(posts.map((r) => r.url.path), ['/api/mission-control/action', '/api/transport/send']);
    expect((jsonDecode(posts[0].body) as Map)['verb'], 'drop');
    final s = jsonDecode(posts[1].body) as Map;
    expect(s['session'], 'lead@rig');
    expect(s['text'], contains('dismissed your question'));
    expect(s['text'], contains('Which colour for the header?'));
    expect(find.textContaining('Not dismissed'), findsNothing);

    sent.clear();
    failSend = true;
    await tester.tap(find.text('Dismiss'));
    await tester.pump();
    await tester.pump();
    expect(sent.where((r) => r.method == 'POST').map((r) => r.url.path), ['/api/mission-control/action', '/api/transport/send'], reason: 'dropped first');
    expect(find.textContaining('lead was not told'), findsOneWidget);
  });

  testWidgets('a runner permission ask is not dismissed: nothing is dropped and nothing is typed into the seat', (tester) async {
    final sent = <http.Request>[];
    final api = OpenRigClient(Host(id: 'h', name: 'h', address: 'x', sshUser: 'u'), httpClient: MockClient((r) async {
      sent.add(r);
      return http.Response('{"qitemId":"q1","state":"pending","tags":["runner-permission"]}', 200);
    }));
    await installFakes();
    final feed = fleet.feedFor(homelab);
    final item = AttentionItem(id: 'queue:q1', kind: 'action', summary: 'Run a command?', asker: 'lead@rig', answerVerb: 'answer', revision: 'r7', recipient: 'me@external');
    await tester.pumpWidget(MaterialApp(theme: ThemeData(extensions: const [Tokens.dark]), home: Scaffold(body: RowDismiss(feed: feed, api: api, item: item))));
    await tester.tap(find.text('Dismiss'));
    await tester.pump();
    await tester.pump();
    expect(sent.where((r) => r.method == 'POST'), isEmpty);
    expect(find.textContaining('permission request'), findsOneWidget);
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

  testWidgets('the same row parked on the person again (a new revision) is an open ask: the field shows, answered state or not', (tester) async {
    AttentionItem at(String rev) => AttentionItem(id: 'queue:q1', kind: 'action', summary: 's', asker: 'lead@rig', answerVerb: 'answer', revision: rev, recipient: 'me@external');
    Future<void> show(String rev) => tester.pumpWidget(MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        home: Scaffold(body: PersonReplyBox(key: const ValueKey('same'), item: at(rev), send: (t, i, r) async {}))));
    await show('r1');
    await tester.enterText(find.byType(TextField), 'Yes');
    await tester.pump();
    await tester.tap(find.text('Send'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(TextField), findsNothing);
    await show('r2');
    await tester.pump();
    expect(find.byType(TextField), findsOneWidget, reason: 'the live box that sent, given the new revision');
    resetRepliedNow();
    await tester.pumpWidget(const SizedBox());
    await show('r2'); // a box built afresh, with the old entry still in the shared state
    repliedNow.value = {'q1': (text: 'old', at: DateTime(2026), revision: 'r1')};
    await tester.pump();
    expect(find.byType(TextField), findsOneWidget, reason: 'an entry for another revision never beats the feed');
  });

  test('another agent: a new row to it with the op id, then the original answered "Sent to X"; an update is dismissed after', () async {
    final sent = <http.Request>[];
    await replyToPerson(_client(sent), _item('action', verb: 'answer'), 'Use the sandbox', 'op9', revision: 'r7', forwardTo: 'impl@rig');
    expect(sent.map((r) => r.url.path), ['/api/queue/create', '/api/mission-control/action']);
    final c = jsonDecode(sent[0].body) as Map, a = jsonDecode(sent[1].body) as Map;
    expect([c['qitemId'], c['destinationSession'], c['sourceSession']], ['op9', 'impl@rig', 'me@external']);
    expect(c['body'], contains('Use the sandbox'));
    expect([a['verb'], a['decision'], a['expectedRevision']], ['answer', 'Sent to impl: Use the sandbox', 'r7']);
    sent.clear();
    await replyToPerson(_client(sent), _item('update'), 'FYI', 'op10', forwardTo: 'impl@rig');
    expect((jsonDecode(sent[0].body) as Map)['destinationSession'], 'impl@rig');
    expect((jsonDecode(sent[1].body) as Map)['verb'], 'dismiss');
  });

  test('the row went to the other agent but the answer was refused: AlreadyForwarded, so nothing else may be written for those words', () async {
    final sent = <http.Request>[];
    final api = OpenRigClient(Host(id: 'h', name: 'h', address: 'x', sshUser: 'u'),
        httpClient: MockClient((r) async {
          sent.add(r);
          return r.url.path == '/api/queue/create' ? http.Response('{}', 200) : http.Response('{"error":"stale"}', 409);
        }));
    await expectLater(replyToPerson(api, _item('action', verb: 'answer'), 'x', 'op1', revision: 'r7', forwardTo: 'impl@rig'),
        throwsA(isA<AlreadyForwarded>().having((e) => e.cause.status, 'status', 409)));
    expect(sent.map((r) => r.url.path), ['/api/queue/create', '/api/mission-control/action']);
  });

  testWidgets('the To picker: the words go to the one chosen; once they are there the field and picker lock, the op id stays, and a 409 says who has them', (tester) async {
    final calls = <String>[];
    var refuse = true;
    await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        home: Scaffold(
            body: PersonReplyBox(
                item: _item('action', verb: 'answer'),
                others: const ['impl@rig'],
                send: (t, i, r) async => calls.add('sender|$i'),
                sendTo: (t, i, r, to) async {
                  calls.add('$to|$i|$t');
                  if (refuse) throw AlreadyForwarded(to, OpenRigException('stale', status: 409));
                }))));
    expect(find.text('To lead'), findsOneWidget);
    await tester.tap(find.text('To lead'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('impl').last);
    await tester.pumpAndSettle();
    expect(find.text('To impl'), findsOneWidget);
    await tester.tap(find.text('To impl'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check), findsOneWidget, reason: 'the current choice is ticked');
    expect(tester.widget<Text>(find.text('impl').last).style!.color, Tokens.light.accent);
    await tester.tap(find.text('impl').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('row is answered "Sent to impl"'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Use the sandbox');
    await tester.pump();
    await tester.tap(find.text('Send'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('impl already has your text. This row changed'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isTrue, reason: 'no edited resend can make a second row');
    refuse = false;
    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump();
    expect(calls, hasLength(2));
    expect(calls[1].split('|')[1], calls[0].split('|')[1], reason: 'the same row id until the answer is confirmed');
  });

  testWidgets("the sheet's Answer link puts the cursor in its own reply field, under a long message, and opens no other screen", (tester) async {
    final store = await installFakes();
    fleet.feedFor(homelab).attention = [
      AttentionItem(id: 'queue:ask', kind: 'action', summary: 's', asker: 'lead@rig', answerVerb: 'answer', revision: 'r1', recipient: 'me@external'),
    ];
    tester.view.physicalSize = const Size(390, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    resetRepliedNow();
    var opened = false;
    final q = QueueItem(id: 'ask', summary: 'Which key?', body: [for (var i = 1; i <= 60; i++) 'line $i'].join('\n'), state: 'pending', sourceSession: 'lead@rig', destinationSession: 'me@external');
    await tester.pumpWidget(AppScope(
        store: store,
        child: MaterialApp(
            theme: buildTheme(Tokens.light, Brightness.light),
            home: Scaffold(body: QueueCardDetail(q: q, byId: const {}, yours: const {'ask'}, actions: const SizedBox(), onAnswer: () => opened = true, onShow: (_) {})))));
    await tester.pump();
    await tester.tap(find.text('Answer'));
    await tester.pumpAndSettle();
    expect(opened, isFalse);
    expect(tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus, isTrue);
    expect(tester.getRect(find.byType(TextField)).bottom, lessThanOrEqualTo(700), reason: 'scrolled into view');
  });

  testWidgets('hit areas: the To chip is 44 tall; Dismiss and a compact action take a tap 20 px below their centre', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    resetRepliedNow();
    var dismissed = 0, reassigned = 0;
    await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        home: Scaffold(
            body: Column(children: [
          PersonReplyBox(item: _item('update'), others: const ['impl@rig'], send: (t, i, r) async {}, sendTo: (t, i, r, to) async {}, dismiss: () async => dismissed++),
          OutlinedButton(onPressed: () => reassigned++, style: compactAction, child: const Text('Reassign…')),
        ]))));
    expect(tester.getSize(find.byType(PopupMenuButton<String?>)).height, greaterThanOrEqualTo(44));
    await tester.tapAt(tester.getCenter(find.text('Dismiss')) + const Offset(0, 20));
    await tester.pump();
    expect(dismissed, 1);
    await tester.tapAt(tester.getCenter(find.text('Reassign…')) + const Offset(0, 20));
    expect(reassigned, 1);
  });

  testWidgets("X already has the words: another box for the row (or one opened later) shows the same lock and the same row id, so no second row can go to X", (tester) async {
    resetRepliedNow();
    final ids = <String>[];
    var refuse = true;
    Widget box(String key) => PersonReplyBox(
        key: ValueKey(key),
        item: _item('action', verb: 'answer'),
        others: const ['impl@rig'],
        send: (t, i, r) async {},
        sendTo: (t, i, r, to) async {
          ids.add(i);
          if (refuse) throw AlreadyForwarded(to, OpenRigException('stale', status: 409));
        });
    Future<void> show(List<Widget> w) => tester.pumpWidget(MaterialApp(theme: buildTheme(Tokens.light, Brightness.light), home: Scaffold(body: Column(children: w))));
    await show([box('a'), box('b')]);
    await tester.tap(find.text('To lead').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('impl').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Use the sandbox');
    await tester.pump();
    await tester.tap(find.text('Send').first);
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('impl already has your text'), findsNWidgets(2), reason: 'the box that wrote it and the other one');
    expect(tester.widgetList<TextField>(find.byType(TextField)).every((t) => t.readOnly && t.controller!.text == 'Use the sandbox'), isTrue);
    await show([box('c')]); // a screen opened later
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('impl already has your text'), findsOneWidget);
    refuse = false;
    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump();
    expect(ids, hasLength(2));
    expect(ids[1], ids[0], reason: 'the reopened box writes the same row id again, never a second row');
  });
}
