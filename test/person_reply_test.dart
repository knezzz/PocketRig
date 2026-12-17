import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/data/needs_you.dart';
import 'package:pocket_rig/data/person_reply.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/inbox/person_reply.dart';
import 'package:pocket_rig/ui/theme.dart';

AttentionItem _item(String kind, {String? verb, String? asker = 'lead@rig'}) => AttentionItem(
    id: kind == 'update' ? 'queue-update:q1' : 'queue:q1', kind: kind, summary: 's', asker: asker, answerVerb: verb, revision: 'r7', recipient: 'me@external');

OpenRigClient _client(List<http.Request> sent, {bool fail = false}) => OpenRigClient(
    Host(id: 'h', name: 'h', address: 'x', sshUser: 'u'),
    httpClient: MockClient((r) async {
      sent.add(r);
      return fail ? http.Response('{"error":"gone"}', 409) : http.Response('{}', 200);
    }));

void main() {
  test('kinds: asks answer, parked rows resolve, updates reply to the sender, permission asks have no box', () {
    expect(replyKind(_item('action', verb: 'answer')), 'answer');
    expect(replyKind(_item('action', verb: 'resolve')), 'resolve');
    expect(replyKind(_item('update')), 'update');
    expect(replyKind(_item('action', verb: 'approve')), isNull);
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

  testWidgets('words changed after a send that may have gone through keep the operation id', (tester) async {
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
    for (final words in ['one', 'two']) {
      await tester.enterText(find.byType(TextField), words);
      await tester.pump();
      await tester.tap(find.text('Send'));
      await tester.pump();
      await tester.pump();
    }
    expect(ids[1], ids[0]);
  });
}
