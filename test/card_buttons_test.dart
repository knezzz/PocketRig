import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: Align(alignment: Alignment.topLeft, child: SizedBox(width: width, child: child)))));
}

void main() {
  Widget bar() => AnswerBar(onAllow: () {}, onDeny: () {}, onAlways: () {});

  testWidgets('permission buttons are three equal widths across the card, Allow once last (the filled one)', (tester) async {
    await pumpIn(tester, 900, bar());
    final deny = tester.getRect(find.widgetWithText(OutlinedButton, 'Deny'));
    final always = tester.getRect(find.widgetWithText(OutlinedButton, 'Always'));
    final allow = tester.getRect(find.widgetWithText(FilledButton, 'Allow once'));
    expect(deny.width, closeTo(always.width, 0.01));
    expect(always.width, closeTo(allow.width, 0.01));
    expect(deny.left, 0);
    expect(always.left, greaterThan(deny.right));
    expect(allow.right, 900, reason: 'the three fill the row to the card\'s edge');
  });

  testWidgets('the permission buttons are the app\'s two sizes: 32 with a mouse, 48 on touch, still one row on a narrow column', (tester) async {
    for (final (desktop, h) in [(true, 32.0), (false, 48.0)]) {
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
    expect(deny.width, greaterThan(100));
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
