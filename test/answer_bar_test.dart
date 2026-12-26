import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/data/loose_agents.dart';
import 'package:pocket_rig/ui/answer_bar.dart';

void main() {
  testWidgets('Deny, Always and Allow once are one row, 48 tall on touch (Allow once the widest, 3:4:6); Always says what it covers under them',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
                width: 358,
                child: AnswerBar(onAllow: () {}, onDeny: () {}, onAlways: () {}, alwaysScope: 'npm run test:integration')))));
    final deny = tester.getRect(find.widgetWithText(OutlinedButton, 'Deny'));
    final always = tester.getRect(find.widgetWithText(OutlinedButton, 'Always'));
    final allow = tester.getRect(find.widgetWithText(FilledButton, 'Allow once'));
    expect(deny.left, lessThan(always.left), reason: 'the same order on every screen');
    expect(always.left, lessThan(allow.left));
    expect(deny.top, allow.top);
    expect(always.top, allow.top, reason: 'one row');
    expect(always.width, greaterThan(deny.width), reason: 'sized by their labels, 3:4:6');
    expect(allow.width, greaterThan(always.width), reason: 'Allow once has the extra width');
    expect(allow.height, 48);
    final scope = find.text('Always allows “npm run test:integration”');
    expect(scope, findsOneWidget, reason: 'the whole pattern, not cut');
    expect(tester.getRect(scope).top, greaterThan(allow.bottom), reason: 'under the buttons');
  });

  for (final w in [264.0, 288.0]) {
    testWidgets('at $w wide (a 320 phone, or a narrow Mac window) Deny, Always and Allow once read whole', (tester) async {
      isDesktop = true; // a mouse: the ratio layout cut Deny to 'D…' here
      addTearDown(() => isDesktop = false);
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(body: SizedBox(width: w, child: AnswerBar(onAllow: () {}, onDeny: () {}, onAlways: () {}, onAllowAuto: () {})))));
      for (final label in ['Deny', 'Always', 'Allow once']) {
        expect(tester.renderObject<RenderParagraph>(find.text(label)).didExceedMaxLines, isFalse, reason: '$label is not cut');
      }
      // The three share the whole width as wide as their words; the ⋯ goes with the links under them, not beside them.
      final allow = tester.getRect(find.widgetWithText(FilledButton, 'Allow once'));
      expect(tester.getRect(find.byTooltip('More ways to answer')).top, greaterThan(allow.bottom));
    });
  }

  test('a hook entry with no time (0) has no last-active time, not 1970', () {
    final a = parseHookFile(jsonEncode([
      {'id': 's', 'cwd': '/w', 'tmux': 't', 'waiting': false, 'at': 0},
    ])).single;
    expect(a.lastActivityAt, isNull);
  });
}
