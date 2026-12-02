import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/ui/chat/message_views.dart' show ToolGroup, UserBubble;
import 'package:pocket_rig/ui/chat_screen.dart';
import 'package:pocket_rig/ui/theme.dart';

import 'golden/fixtures.dart';

/// The Mac's chat runs edge to edge: no outer margin, full-width rows with hairlines; only the messages keep a text gutter.
void main() {
  testWidgets('Mac chat: the tool group is a full-width flat row (hairlines, no radius or side borders), messages keep the 12 text gutter, the composer is a full-width row',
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
      expect(tester.getRect(text.first).left - list.left, greaterThanOrEqualTo(12), reason: 'messages are inset by the 12 text gutter');
    }
    final composer = tester.getRect(find.byType(Composer));
    expect(composer.left, list.left);
    expect(composer.right, list.right);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
