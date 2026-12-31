import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/ui/chat/message_views.dart' show SeatMessage, ToolGroup, UserBubble;
import 'package:pocket_rig/ui/chat_screen.dart';

import 'golden/fixtures.dart';

/// The Mac's chat runs edge to edge: no outer margin, full-width rows with hairlines; only the messages keep a text gutter.
void main() {
  testWidgets('Mac chat: the tool group is a full-width flat row (hairlines, no radius or side borders), messages keep the text gutter, the composer is a full-width row',
      (tester) async {
    final store = await installFakes();
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        home: phone(store, ChatScreen(rigName: 'conveyor', seat: seatFromFixture('r-conveyor', 'impl'), asChat: true))));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final list = tester.getRect(find.descendant(of: find.byType(ChatPage), matching: find.byType(ListView)).first);
    final group = find.byType(ToolGroup);
    expect(group, findsWidgets);
    final g = tester.getRect(group.first);
    expect(g.left, list.left, reason: 'the tool group runs edge to edge');
    expect(g.right, list.right);
    final box = tester.widget<DecoratedBox>(find.descendant(of: group.first, matching: find.byType(DecoratedBox)).first).decoration as BoxDecoration;
    expect(box.borderRadius, isNull, reason: 'no radius');
    final border = box.border! as Border;
    expect(border.left, BorderSide.none, reason: 'no side borders');
    expect(border.top.width, 1, reason: 'a hairline above');
    expect(border.bottom.width, 1, reason: 'and below');
    // A message keeps the text gutter.
    final text = find.descendant(of: find.byType(ChatPage), matching: find.byType(UserBubble));
    if (text.evaluate().isNotEmpty) {
      expect(tester.getRect(text.first).left - list.left, greaterThanOrEqualTo(8), reason: 'messages are inset by the 8 text gutter');
    }
    final composer = tester.getRect(find.byType(Composer));
    expect(composer.left, list.left);
    expect(composer.right, list.right);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Mac chat: another agent\'s message runs edge to edge like a tool group, with a hairline above and below', (tester) async {
    final store = await installFakes();
    extraChatLog = [
      {
        'type': 'user',
        'uuid': 'seat1',
        'message': {
          'role': 'user',
          'content': '\n\n<pasted_content id="8a71">\nFrom: dev-build@acme\nTo: lead@acme\nSent: 12-28 13:52Z\n---\nThe build is ready.\n---\n'
              '↩ Reply: rig send dev-build@acme "..."\n</pasted_content id="8a71">',
        },
      },
    ];
    addTearDown(() => extraChatLog = []);
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        home: phone(store, ChatScreen(rigName: 'conveyor', seat: seatFromFixture('r-conveyor', 'impl'), asChat: true))));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final list = tester.getRect(find.descendant(of: find.byType(ChatPage), matching: find.byType(ListView)).first);
    final row = tester.getRect(find.byType(SeatMessage));
    expect((row.left, row.right), (list.left, list.right));
    final lines = tester.widget<DecoratedBox>(find.descendant(of: find.byType(SeatMessage), matching: find.byType(DecoratedBox)).first);
    expect(lines.position, DecorationPosition.foreground, reason: 'the row\'s tint must not cover its hairlines');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  for (final (desktop, pad) in [(true, const EdgeInsets.symmetric(horizontal: 8, vertical: 4)), (false, const EdgeInsets.symmetric(horizontal: 14, vertical: 10))]) {
    testWidgets('a user bubble\'s padding: ${desktop ? 'Mac 8 x 4' : 'phone 14 x 10'}', (tester) async {
      isDesktop = desktop;
      addTearDown(() => isDesktop = false);
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: UserBubble('hello'))));
      final bubble = find.byWidgetPredicate((w) => w is Container && w.padding == pad && w.decoration is BoxDecoration);
      expect(bubble, findsOneWidget);
    });
  }
}
