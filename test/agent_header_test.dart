import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/terminal/transport.dart';
import 'package:pocket_rig/ui/agent_header.dart';
import 'package:pocket_rig/ui/chat_screen.dart';
import 'package:pocket_rig/ui/progress_bar.dart';
import 'package:pocket_rig/ui/status_shape.dart';
import 'package:pocket_rig/ui/terminal_screen.dart';

import 'golden/fixtures.dart';

void main() {
  testWidgets('chat and terminal share one AgentHeader: the agent icon at the mark, the name, Terminal | Chat; a phone adds the context bar',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = await installFakes();
    final seat = seatFromFixture('r-conveyor', 'lead');
    for (final screen in <Widget>[
      ChatScreen(rigName: 'conveyor', seat: seat, asChat: true),
      TerminalScreen(target: SeatTarget('conveyor', seat)),
    ]) {
      await tester.pumpWidget(MaterialApp(home: phone(store, screen)));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(AgentHeader), findsOneWidget, reason: '${screen.runtimeType}');
      final header = find.byType(AgentHeader);
      // The name row comes first; the rig's seat tabs under it repeat the name once the seat poll answers.
      expect(find.descendant(of: header, matching: find.text('lead')), findsWidgets);
      expect(find.descendant(of: header, matching: find.byType(StatusIcon)), findsOneWidget, reason: 'the runtime logo');
      expect(find.descendant(of: header, matching: find.byTooltip('Claude Code')), findsOneWidget);
      final mark = find.descendant(of: header, matching: find.byType(StatusShape)).first; // the name row comes first
      expect(tester.widget<StatusShape>(mark).status, Status.of(seat.state));
      expect(tester.getCenter(mark).dx, greaterThan(tester.getTopRight(find.descendant(of: header, matching: find.text('lead')).first).dx), reason: 'after the name');
      // One button: the other view's name.
      expect(find.descendant(of: header, matching: find.widgetWithText(OutlinedButton, screen is ChatScreen ? 'Terminal' : 'Chat')), findsOneWidget);
      if (seat.contextUsedPercent != null) {
        expect(find.descendant(of: header, matching: find.byType(ContextBar)), findsOneWidget, reason: 'the phone row');
      }
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('on the Mac every agent header has the context % before Info and a 2 px line along its bottom edge (no phone bar)', (tester) async {
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = await installFakes();
    final seat = seatFromFixture('r-conveyor', 'lead');
    final pct = seat.contextUsedPercent!;
    for (final screen in <Widget>[
      ChatScreen(rigName: 'conveyor', seat: seat, asChat: true),
      TerminalScreen(target: SeatTarget('conveyor', seat)),
    ]) {
      await tester.pumpWidget(MaterialApp(home: phone(store, screen)));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final header = find.byType(AgentHeader);
      expect(find.descendant(of: header, matching: find.byType(ContextBar)), findsNothing, reason: 'no phone row on the Mac');
      expect(find.descendant(of: header, matching: find.text('${pct.round()}%')), findsOneWidget, reason: '${screen.runtimeType}: the %');
      final line = find.descendant(of: header, matching: find.byType(FractionallySizedBox));
      expect(line, findsOneWidget);
      expect(tester.widget<FractionallySizedBox>(line).widthFactor, closeTo(pct / 100, .001), reason: 'its width is the percent of the header');
      expect(tester.getSize(find.ancestor(of: line, matching: find.byType(Align)).first).height, 2, reason: '2 px high');
      expect(tester.getBottomLeft(line).dy, tester.getBottomLeft(header).dy, reason: 'along the bottom edge');
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('on a wide window the header is one row: the name sits level with Switch to terminal', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = await installFakes();
    await tester.pumpWidget(MaterialApp(
        home: phone(store, ChatScreen(rigName: 'conveyor', seat: seatFromFixture('r-conveyor', 'lead'), asChat: true))));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final header = find.byType(AgentHeader);
    final name = tester.getCenter(find.descendant(of: header, matching: find.text('lead')).first); // the seat tabs repeat it
    final terminal = tester.getCenter(find.descendant(of: header, matching: find.text('Switch to terminal')));
    expect((name.dy - terminal.dy).abs(), lessThan(6), reason: 'one row, not stacked lines');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the branch chip has the worktree\'s name under it for a seat in a worktree, and nothing under it in the main checkout', (tester) async {
    tester.view.physicalSize = const Size(1000, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Widget header(String cwd) => MaterialApp(
        home: Scaffold(
            body: AgentHeader(
                seat: Seat.fromJson({'rigId': 'r', 'logicalId': 'x', 'runtime': 'claude-code', 'cwd': cwd}),
                title: 'x',
                subtitle: const Text('sub'),
                menuTooltip: 'Menu',
                onMenu: () {},
                branch: 'fix-ci')));
    await tester.pumpWidget(header('/w/app/.claude/worktrees/api-retry'));
    expect(find.text('fix-ci'), findsOneWidget);
    expect(find.text('api-retry'), findsOneWidget);
    expect(tester.getTopLeft(find.text('api-retry')).dy, greaterThan(tester.getBottomLeft(find.text('fix-ci')).dy - 1));
    await tester.pumpWidget(header('/w/app'));
    expect(find.text('fix-ci'), findsOneWidget);
    expect(find.text('api-retry'), findsNothing);
  });
}
