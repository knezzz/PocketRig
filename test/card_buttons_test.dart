import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/theme.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/ui/answer_bar.dart';
import 'package:pocket_rig/ui/chat/permission_dock.dart';
import 'package:pocket_rig/ui/chat/question_card.dart';
import 'package:pocket_rig/ui/chat/session_pills.dart' show chatGutter;
import 'package:pocket_rig/ui/permission_card.dart';

import 'chat_questions_test.dart' show ask, q;

Future<void> pumpIn(WidgetTester tester, double width, Widget child) async {
  tester.view.physicalSize = Size(width + 40, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: buildTheme(Tokens.light, Brightness.light), home: Scaffold(body: Align(alignment: Alignment.topLeft, child: SizedBox(width: width, child: child)))));
}

void main() {
  Widget bar() => AnswerBar(onAllow: () {}, onDeny: () {}, onAlways: () {});

  testWidgets('on a wide card the answers sit together at the left, Always names its scope, Open agent is at the right', (tester) async {
    await pumpIn(tester, 900, AnswerBar(onAllow: () {}, onDeny: () {}, onAlways: () {}, alwaysScope: 'npm run', onOpen: () {}));
    final deny = tester.getRect(find.widgetWithText(OutlinedButton, 'Deny'));
    final always = tester.getRect(find.widgetWithText(OutlinedButton, 'Always allow “npm run”'));
    final allow = tester.getRect(find.widgetWithText(FilledButton, 'Allow once'));
    expect(deny.left, 0);
    expect(always.left, deny.right + 8);
    expect(allow.left, always.right + 8);
    expect(tester.getRect(find.widgetWithText(TextButton, 'Open agent')).right, 900);
    expect(find.text('Always allows “npm run”'), findsNothing, reason: 'the button says it');
  });

  testWidgets('permission buttons: from 320 up they share the width 3:4:6 by their labels (Allow once the widest); on a 320 phone they are as wide as their words, 10 px padding, 8 px gaps; one filled line',
      (tester) async {
    for (final width in [288.0, 480.0]) {
      await pumpIn(tester, width, bar());
      final deny = tester.getRect(find.widgetWithText(OutlinedButton, 'Deny'));
      final always = tester.getRect(find.widgetWithText(OutlinedButton, 'Always'));
      final allow = tester.getRect(find.widgetWithText(FilledButton, 'Allow once'));
      expect(allow.width, greaterThan(always.width), reason: 'Allow once is the widest');
      if (width < 320) { // a 320 phone's bar
        expect(always.left - deny.right, closeTo(8, 0.01), reason: 'gaps');
        expect(allow.left - always.right, closeTo(8, 0.01), reason: 'gaps');
        expect(allow.right, lessThanOrEqualTo(width));
        for (final l in ['Deny', 'Always', 'Allow once']) {
          expect(tester.renderObject<RenderParagraph>(find.text(l)).didExceedMaxLines, isFalse, reason: '$l whole at $width');
        }
      } else {
        expect(always.width / deny.width, closeTo(4 / 3, 0.05), reason: '$width');
        expect(allow.right, closeTo(width, 0.01));
      }
      expect(tester.getSize(find.text('Allow once')).height, lessThan(24), reason: 'one line, not wrapped to an outline-looking block');
      expect({deny.top, always.top, allow.top}, hasLength(1), reason: 'one row');
    }
  });

  testWidgets('no label is cut in the Inbox column\'s card (about 340 wide, the bar 284), with the ⋯, on the Mac and on touch', (tester) async {
    for (final (desktop, width) in [(true, 284.0), (true, 340.0), (false, 312.0)]) {
      isDesktop = desktop;
      addTearDown(() => isDesktop = false);
      await pumpIn(tester, width, AnswerBar(onAllow: () {}, onDeny: () {}, onAlways: () {}, onAllowAuto: () {}, alwaysScope: 'npm run'));
      for (final label in ['Deny', 'Always', 'Allow once']) {
        final p = tester.renderObject<RenderParagraph>(find.text(label));
        expect(p.didExceedMaxLines, isFalse, reason: '$label at $width (${desktop ? 'Mac' : 'touch'})');
        expect(tester.getSize(find.text(label)).width, lessThanOrEqualTo(tester.getSize(find.ancestor(of: find.text(label), matching: find.byType(Material)).first).width));
      }
    }
  });

  testWidgets('on a wide card the ⋯ follows Allow once', (tester) async {
    await pumpIn(tester, 900, AnswerBar(onAllow: () {}, onDeny: () {}, onAlways: () {}, onAllowAuto: () {}));
    final allow = tester.getRect(find.widgetWithText(FilledButton, 'Allow once'));
    expect(tester.getRect(find.byTooltip('More ways to answer')).left, allow.right + 8);
  });

  testWidgets('the permission buttons are the app\'s two sizes: 44 with a mouse (the canvas), 48 on touch, still one row on a narrow column', (tester) async {
    for (final (desktop, h) in [(true, 44.0), (false, 48.0)]) {
      isDesktop = desktop;
      addTearDown(() => isDesktop = false);
      await pumpIn(tester, 320, bar());
      // The button's drawn box (its tap area pads out to 48 on touch regardless).
      Rect drawn(Finder button) => tester.getRect(find.descendant(of: button, matching: find.byType(InkWell)).first);
      final deny = drawn(find.widgetWithText(OutlinedButton, 'Deny'));
      final always = drawn(find.widgetWithText(OutlinedButton, 'Always'));
      final allow = drawn(find.widgetWithText(FilledButton, 'Allow once'));
      expect([deny.height, always.height, allow.height], [h, h, h]);
      expect({deny.top, always.top, allow.top}, hasLength(1), reason: 'one row');
    }
  });

  testWidgets('on a phone-width card the three buttons still share the width', (tester) async {
    await pumpIn(tester, 360, bar());
    final deny = tester.getRect(find.widgetWithText(OutlinedButton, 'Deny'));
    final allow = tester.getRect(find.widgetWithText(FilledButton, 'Allow once'));
    expect(deny.width, greaterThan(70));
    expect(allow.right, 360);
    expect(deny.left, 0);
  });

  testWidgets('a question card\'s buttons keep their size on a wide card: Decline at the left, Send at the right edge', (tester) async {
    await pumpIn(tester, 900, QuestionCard(seatName: 'lead', questions: AskQuestion.from(ask([q('Color')]))!, onSend: (_, __) {}, onDecline: () {}));
    final decline = tester.getRect(find.widgetWithText(OutlinedButton, 'Decline'));
    final send = tester.getRect(find.widgetWithText(FilledButton, 'Send answer'));
    expect(decline.width, 140);
    expect(send.width, 160);
    expect(send.right, lessThanOrEqualTo(900 - 12), reason: 'inside the card\'s padding');
    expect(send.right, greaterThan(900 - 14), reason: 'at its right edge');
  });

  testWidgets('the permission card above the composer starts at the transcript\'s own inset', (tester) async {
    await pumpIn(
        tester,
        900,
        PermissionDock(
            who: 'lead', ask: PermissionAsk(tool: 'Bash', detail: 'ls'), question: 'Allow?', onAllow: () {}, onDeny: () {}, desktop: false));
    final card = tester.getRect(find.descendant(of: find.byType(PermissionCard), matching: find.byType(DecoratedBox)).first);
    expect(card.left, chatGutter);
    expect(card.right, 900 - chatGutter);
  });
}
