import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/models.dart' show QueueItem;
import 'package:pocket_rig/terminal/transport.dart' show debugOpenTerminal;
import 'package:pocket_rig/ui/chat_screen.dart' show ChatScreen;
import 'package:pocket_rig/ui/terminal_screen.dart' show TerminalScreen;
import 'package:pocket_rig/ui/rig/rig_chat.dart' show HandoffDetail, RigChatMessage;
import 'package:pocket_rig/ui/rig/seats_tab.dart' show SeatList;
import 'package:pocket_rig/ui/rig/queue_board.dart' show BoardColumn, QueueCard, QueueCardDetail;
import 'package:pocket_rig/ui/rig/work_queue_screen.dart' show WorkScreen;
import 'package:pocket_rig/ui/kit.dart' show PageHeader, Segmented;
import 'package:pocket_rig/ui/rig_screen.dart';

import 'golden/fixtures.dart';

void main() {
  Future<void> open(WidgetTester tester, Size size, {String name = 'conveyor'}) async {
    final store = await installFakes();
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await fleet.feedFor(homelab).refresh();
    final rig = fleet.feedFor(homelab).rigs.map((r) => r.rig).firstWhere((r) => r.name == name);
    await tester.pumpWidget(MaterialApp(home: phone(store, RigScreen(rig: rig, projectName: 'app'))));
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  for (final width in [1280.0, 1600.0]) {
    testWidgets('Agents at $width wide: the list is one card, 760 at most, at the left margin; no side column', (tester) async {
      await open(tester, Size(width, 900));
      final list = tester.getRect(find.byType(SeatList));
      expect(list.width, 760);
      expect(list.left, 20, reason: 'the body padding, not a centred column');
      expect(find.textContaining('Work ·'), findsNothing, reason: 'Work is its own tab');
      await close(tester);
    });
  }

  testWidgets('Agents on a narrow page: the list takes the width between the margins', (tester) async {
    await open(tester, const Size(500, 900));
    final list = tester.getRect(find.byType(SeatList));
    expect((list.left, list.right), (20, 480));
    await close(tester);
  });

  for (final width in [1280.0, 1600.0]) {
    testWidgets('Work at $width wide: the board, four columns side by side; a card opens a dialog over it, Esc closes it', (tester) async {
      isDesktop = true;
      addTearDown(() => isDesktop = false);
      await open(tester, Size(width, 900));
      await tester.tap(find.descendant(of: find.byType(RigScreen), matching: find.textContaining('Work')).first);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      final heads = [for (final c in BoardColumn.values) tester.getRect(find.text(c.label).first)];
      for (var i = 1; i < heads.length; i++) {
        expect(heads[i].top, heads[0].top, reason: 'the four columns sit side by side');
        expect(heads[i].left, greaterThan(heads[i - 1].right));
      }
      // Each card in its column: pending in To do, in progress, blocked in Waiting.
      double colOf(String summary) => tester.getRect(find.widgetWithText(QueueCard, summary)).left;
      expect(colOf('Router retry diff'), lessThan(heads[1].left));
      expect(colOf('Slice 3 — retry 409s'), inInclusiveRange(heads[1].left - 20, heads[2].left));
      expect(colOf('Integration suite on staging'), greaterThan(heads[2].left - 20));
      expect(find.byType(HandoffDetail), findsNothing, reason: 'no side pane: the board keeps its width');
      await tester.tap(find.text('Router retry diff'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byType(QueueCardDetail), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(Dialog), findsNothing);
      await close(tester);
    });
  }

  testWidgets('a card\'s dialog has Open <owner>: the chat for Claude and the terminal otherwise', (tester) async {
      isDesktop = true;
      addTearDown(() => isDesktop = false);
    debugOpenTerminal = (h, t) async => FakeTerminal('ssh', lines: const ['hello']);
    addTearDown(() => debugOpenTerminal = null);
    await open(tester, const Size(1280, 900));
    await tester.tap(find.descendant(of: find.byType(RigScreen), matching: find.textContaining('Work')).first);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    // An item to lead (Claude Code): its chat, the dialog closed first.
    await tester.tap(find.text('Integration suite on staging'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.widgetWithText(FilledButton, 'Open lead'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(tester.widget<ChatScreen>(find.byType(ChatScreen)).seat.logicalId, 'lead');
    await tester.pageBack();
    await tester.pumpAndSettle();
    // An item to impl (Codex): its terminal.
    await tester.tap(find.text('Slice 3 — retry 409s'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.widgetWithText(FilledButton, 'Open impl'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(TerminalScreen), findsOneWidget);
    await close(tester);
  });

  testWidgets('a HandoffDetail without a seat to open (the sheet) has no Open button', (tester) async {
    final item = QueueItem.fromJson(queue.first);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: HandoffDetail(item: item))));
    await tester.pump();
    expect(find.textContaining('Open '), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Handoffs wide is the same split: messages at the left, the chosen one\'s card beside them', (tester) async {
    await open(tester, const Size(1280, 900));
    await tester.tap(find.descendant(of: find.byType(RigScreen), matching: find.textContaining('Work')).first);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Handoffs'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(RigChatMessage), findsWidgets);
    final detail = find.byType(HandoffDetail);
    expect(detail, findsOneWidget);
    expect(tester.getRect(detail).left, greaterThan(tester.getRect(find.byType(RigChatMessage).first).right));
    await close(tester);
  });

  testWidgets('the Board | Handoffs | Progress switch sits in the same place on Board and Handoffs, at 900 and at 1280', (tester) async {
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    final store = await installFakes();
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await fleet.feedFor(homelab).refresh();
    final rig = fleet.feedFor(homelab).rigs.map((r) => r.rig).firstWhere((r) => r.name == 'conveyor');
    for (final w in [900.0, 1280.0]) {
      tester.view.physicalSize = Size(w, 900);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(MaterialApp(home: phone(store, WorkScreen(rig: rig))));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      final onBoard = tester.getRect(find.byType(Segmented<int>));
      await tester.tap(find.text('Handoffs'));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(tester.getRect(find.byType(Segmented<int>)), onBoard, reason: 'the switch does not move or stretch between views at $w');
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the Work page at 1280: a full-width header, a labelled Add a task, the board; a card\'s dialog reads its history', (tester) async {
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    final store = await installFakes();
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await fleet.feedFor(homelab).refresh();
    final rig = fleet.feedFor(homelab).rigs.map((r) => r.rig).firstWhere((r) => r.name == 'conveyor');
    await tester.pumpWidget(MaterialApp(home: phone(store, WorkScreen(rig: rig))));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(tester.getSize(find.byType(PageHeader)).width, 1280);
    expect(find.text('Add a task'), findsOneWidget);
    expect(find.byTooltip('Add a task'), findsNothing, reason: 'a labelled button, not an icon');
    expect(find.text('conveyor · Work'), findsOneWidget);
    expect(find.text('Board'), findsOneWidget);
    expect(find.text('Handoffs'), findsOneWidget);
    expect(find.text('Everyone'), findsOneWidget);
    expect(find.text('All missions'), findsOneWidget);
    expect(find.byType(QueueCard), findsNWidgets(4));
    await tester.tap(find.text('Integration suite on staging'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.textContaining('staging is down', findRichText: true), findsWidgets, reason: 'the demo daemon answers the history the dialog reads');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Work with nothing queued says so, with Add to queue', (tester) async {
    await open(tester, const Size(1280, 900), name: 'research-team');
    await tester.tap(find.descendant(of: find.byType(RigScreen), matching: find.textContaining('Work')).first);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('No tasks in research-team yet.'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Add to queue'), findsOneWidget);
    expect(find.byType(QueueCard), findsNothing);
    await close(tester);
  });

  testWidgets('Work below 800 is one column at a time, the four as count chips; a tap opens the sheet', (tester) async {
    await open(tester, const Size(760, 900));
    await tester.tap(find.descendant(of: find.byType(RigScreen), matching: find.textContaining('Work')).first);
    // The tab reads its tasks when it is first shown (a hidden tab reads nothing).
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    // Nothing waits for you: it opens on In progress.
    expect(find.text('In progress'), findsOneWidget, reason: 'the chip');
    expect(find.text('Slice 3 — retry 409s'), findsOneWidget);
    expect(find.text('Integration suite on staging'), findsNothing, reason: 'Waiting on something else is another chip');
    await tester.tap(find.text('Waiting'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Integration suite on staging'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
