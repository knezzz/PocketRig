import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/chat/rig_envelope.dart';
import 'package:pocket_rig/ui/chat/message_views.dart';
import 'package:pocket_rig/ui/theme.dart';

const _env = 'From: dev-build@acme\nTo: lead@acme\nSent: 12-28 13:52Z · gen 1a2b\n---\nTests pass.\nTwo lines.\n---\n↩ Reply: rig send dev-build@acme "..."';

Future<void> _show(WidgetTester tester, String text) => tester.pumpWidget(MaterialApp(
    theme: buildTheme(Tokens.light, Brightness.light), home: Scaffold(body: UserBubble(text))));

void main() {
  test('parses the sender and the body; the gen id is optional', () {
    final e = RigEnvelope.parse(_env)!;
    expect((e.from, e.to, e.sent, e.body), ('dev-build@acme', 'lead@acme', '12-28 13:52Z · gen 1a2b', 'Tests pass.\nTwo lines.'));
    expect(RigEnvelope.parse(_env.replaceFirst(' · gen 1a2b', ''))!.body, 'Tests pass.\nTwo lines.');
  });

  test('a partial envelope is not one', () {
    expect(RigEnvelope.parse('hello'), isNull);
    expect(RigEnvelope.parse(_env.replaceFirst('To: lead@acme\n', '')), isNull);
    expect(RigEnvelope.parse(_env.split('↩').first), isNull);
    expect(RigEnvelope.parse(_env.replaceFirst('Tests pass.\nTwo lines.', '')), isNull);
  });

  test('a daemon envelope ends with its own footer line, which is dropped in both modes', () {
    const t = 'From: daemon@kernel\nTo: lead@acme\nSent: 12-28 13:58Z\n---\nA row is waiting.\n---\n↩ Sent by OpenRig itself, not by a seat. Act on the row it names.';
    for (final strict in [true, false]) {
      final e = RigEnvelope.parse(t, strict: strict)!;
      expect((e.from, e.body), ('daemon@kernel', 'A row is waiting.'));
    }
  });

  test('not strict: found anywhere, Reply line optional, To kept whole', () {
    const t = 'intro\nFrom: a@r\nTo: b@r, c@r\nSent: 12-28 13:52Z\n---\nhi';
    final e = RigEnvelope.parse(t, strict: false)!;
    expect((e.from, e.to, e.body), ('a@r', 'b@r, c@r', 'hi'));
    expect(RigEnvelope.parse(t), isNull);
  });

  testWidgets('an envelope is one folded line from the seat; a tap opens its whole text, another folds it', (tester) async {
    await _show(tester, _env);
    expect(find.byType(SeatMessage), findsOneWidget);
    final line = find.textContaining('Message from dev-build', findRichText: true);
    expect(find.text('Message from dev-build  Tests pass.', findRichText: true), findsOneWidget);
    expect(find.textContaining('Two lines.'), findsNothing);
    await tester.tap(line);
    await tester.pumpAndSettle();
    expect(find.text('Tests pass.\nTwo lines.'), findsOneWidget);
    expect(find.textContaining('Sent:'), findsNothing);
    expect(find.textContaining('Reply:'), findsNothing);
    await tester.tap(line);
    await tester.pumpAndSettle();
    expect(find.textContaining('Two lines.'), findsNothing);
  });

  testWidgets('a queue handoff says so, with its summary; the opened text is whole', (tester) async {
    const body = 'Queue handoff: qitem-1 - check your queue. Summary: Review the login page';
    await _show(tester, _env.replaceFirst('Tests pass.\nTwo lines.', body));
    final line = find.text('Handoff from dev-build  Review the login page', findRichText: true);
    expect(line, findsOneWidget);
    await tester.tap(line);
    await tester.pumpAndSettle();
    expect(find.text(body), findsOneWidget);
  });

  testWidgets('a normal message is the same bubble', (tester) async {
    await _show(tester, 'Please run the tests');
    expect(find.byType(SeatMessage), findsNothing);
    expect(find.text('Please run the tests'), findsOneWidget);
  });

  testWidgets('a malformed envelope keeps all its text in the plain bubble', (tester) async {
    final bad = _env.split('↩').first;
    await _show(tester, bad);
    expect(find.byType(SeatMessage), findsNothing);
    expect(find.textContaining('From: dev-build@acme', findRichText: true), findsOneWidget);
  });
}
