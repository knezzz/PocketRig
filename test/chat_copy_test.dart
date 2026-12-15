import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart';
import 'package:pocket_rig/ui/chat/message_views.dart';

const _reply = 'Here is the plan:\n\n- first item\n- second item\n\n| Name | Role |\n|------|------|\n| Ada | Backend |\n\nDone.';

/// The Mac's chat: one SelectionArea around the list. [list] false: a phone's, where each message is its own.
Widget _chat({bool list = true}) {
  final rows = ListView(children: const [
    UserBubble('please plan it'),
    MessageCopy(text: _reply, child: AssistantBody(_reply, renderMermaid: false)),
  ]);
  return MaterialApp(home: Scaffold(body: list ? SelectionArea(child: rows) : rows));
}

void main() {
  late String? clip;
  setUp(() {
    clip = null;
    isDesktop = true;
  });
  tearDown(() => isDesktop = false);

  void mockClipboard(WidgetTester tester) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clip = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  }

  testWidgets('one drag from the user bubble through the list and the table to the end selects all of it', (tester) async {
    mockClipboard(tester);
    await tester.pumpWidget(_chat());
    final g = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await g.down(tester.getTopLeft(find.text('please plan it')) + const Offset(2, 4));
    await tester.pump();
    final end = tester.getBottomRight(find.text('Done.')) + const Offset(-1, -2);
    for (var i = 1; i <= 10; i++) {
      await g.moveTo(Offset.lerp(tester.getTopLeft(find.text('please plan it')), end, i / 10)!);
      await tester.pump(const Duration(milliseconds: 20));
    }
    await g.up();
    await tester.pump();
    // ignore: deprecated_member_use
    tester.state<SelectableRegionState>(find.byType(SelectableRegion)).copySelection(SelectionChangedCause.toolbar);
    await tester.pump();
    for (final part in ['please plan it', 'Here is the plan', 'first item', 'second item', 'Backend', 'Ada', 'Done']) {
      expect(clip, contains(part), reason: part);
    }
  });

  testWidgets('hovering a message shows Copy message, which copies its whole text, markdown as written', (tester) async {
    mockClipboard(tester);
    await tester.pumpWidget(_chat());
    expect(find.byTooltip('Copy message'), findsNothing);
    final m = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await m.addPointer(location: Offset.zero);
    addTearDown(m.removePointer);
    await m.moveTo(tester.getCenter(find.text('first item')));
    await tester.pump();
    expect(find.byTooltip('Copy message'), findsOneWidget);
    await tester.tap(find.byTooltip('Copy message'));
    await tester.pump();
    expect(clip, _reply);
    await tester.pump(const Duration(seconds: 3));
    await m.moveTo(const Offset(790, 590));
    await tester.pump();
    expect(find.byTooltip('Copy message'), findsNothing);
  });

  testWidgets('on a phone nothing shows on hover, and the message keeps its own block selection', (tester) async {
    isDesktop = false;
    await tester.pumpWidget(_chat(list: false));
    final m = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await m.addPointer(location: Offset.zero);
    addTearDown(m.removePointer);
    await m.moveTo(tester.getCenter(find.text('first item')));
    await tester.pump();
    expect(find.byTooltip('Copy message'), findsNothing);
    expect(find.byType(SelectionArea), findsNothing, reason: 'a list-wide area would take the swipe between agents');
  });
}
