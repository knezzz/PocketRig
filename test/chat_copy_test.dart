import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart';
import 'package:pocket_rig/ui/chat/message_views.dart';
import 'package:pocket_rig/ui/chat/selection_join.dart';

const _reply = 'Here is the plan:\n\n- first item\n- second item\n\n```dart\nvar a = 1;\n```\n\n| Name | Role |\n|------|------|\n| Ada | Backend |\n| Bob | Frontend |\n\nDone.';

/// The Mac's chat: one SelectionArea around the list. [list] false: a phone's, where each message is its own.
Widget _chat({bool list = true}) {
  final join = SelectionJoin();
  Widget row(Widget w) => list ? RowSelection(join: join, child: w) : w;
  final rows = ListView(children: [
    row(const UserBubble('please plan it')),
    row(const MessageCopy(text: _reply, child: AssistantBody(_reply, renderMermaid: false))),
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
    expect(
        clip,
        'please plan it\nHere is the plan:\n• first item\n• second item\nvar a = 1;\nName\tRole\nAda\tBackend\nBob\tFrontend\nDone.',
        reason: 'blocks, list items and table rows on their own lines, table cells split by a tab');
  });

  double copyOpacity(WidgetTester tester) =>
      tester.widget<Opacity>(find.ancestor(of: find.byTooltip('Copy message').last, matching: find.byType(Opacity)).first).opacity;

  testWidgets('hovering a message shows Copy message, in a gutter beside the text, which copies its whole text as written', (tester) async {
    mockClipboard(tester);
    await tester.pumpWidget(_chat());
    expect(copyOpacity(tester), 0);
    final m = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await m.addPointer(location: Offset.zero);
    addTearDown(m.removePointer);
    await m.moveTo(tester.getCenter(find.text('first item')));
    await tester.pump();
    expect(copyOpacity(tester), 1);
    final button = tester.getRect(find.byTooltip('Copy message').last);
    expect(tester.getRect(find.text('Here is the plan:')).right, lessThanOrEqualTo(button.left), reason: 'the button never covers the text');
    expect(tester.getRect(find.byTooltip('Copy code')).right, lessThanOrEqualTo(button.left), reason: 'not on the code block\'s Copy');
    await tester.tap(find.byTooltip('Copy message').last);
    await tester.pump();
    expect(clip, _reply);
    await tester.pump(const Duration(seconds: 3));
    await m.moveTo(const Offset(790, 590));
    await tester.pump();
    expect(copyOpacity(tester), 0);
  });

  testWidgets('Copy message is in the semantics tree while it is clear, found by its label', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_chat());
    await tester.pump();
    expect(copyOpacity(tester), 0);
    for (final e in find.bySemanticsLabel(RegExp('Copy message')).evaluate()) {
      expect('Copy message'.allMatches(tester.getSemantics(find.byWidget(e.widget)).label).length, 1, reason: 'read once, not doubled by the tooltip');
    }
    expect(find.bySemanticsLabel(RegExp('Copy message')), findsWidgets);
    handle.dispose();
  });

  testWidgets('Copy message can be reached with Tab and shows while it has focus', (tester) async {
    await tester.pumpWidget(_chat());
    for (var i = 0; i < 6 && copyOpacity(tester) == 0; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(copyOpacity(tester), 1, reason: 'focus reveals it');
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
