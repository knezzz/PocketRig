import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/ui/chat_screen.dart';

import 'golden/fixtures.dart';

void main() {
  testWidgets('in the real chat, with no hover at all, Tab reaches a message\'s Copy message', (tester) async {
    final store = await installFakes();
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: phone(store, ChatScreen(rigName: 'conveyor', seat: seatFromFixture('r-conveyor', 'impl'), asChat: true))));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byTooltip('Copy message'), findsWidgets, reason: 'built without any hover');
    var reached = false;
    final seen = <String>[];
    for (var i = 0; i < 80 && !reached; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final ctx = FocusManager.instance.primaryFocus?.context;
      if (ctx == null) continue;
      seen.add(ctx.widget.runtimeType.toString());
      ctx.visitAncestorElements((a) {
        if (a.widget is Tooltip && (a.widget as Tooltip).message == 'Copy message') reached = true;
        return !reached;
      });
    }
    expect(reached, isTrue, reason: 'focus visited: ${seen.take(40).join(', ')}');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
