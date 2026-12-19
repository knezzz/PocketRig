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
  testWidgets('chat and terminal share one AgentHeader: the agent icon at the mark, the name, Chat | Terminal; no context bar (Details has it)',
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
      // Both segments, the view on screen filled.
      expect(find.descendant(of: header, matching: find.byIcon(Icons.chat_bubble_outline)), findsOneWidget);
      expect(find.descendant(of: header, matching: find.byIcon(Icons.terminal)), findsOneWidget);
      expect(find.descendant(of: header, matching: find.byType(ContextBar)), findsNothing, reason: 'context lives in Details');
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('on the Mac no agent header carries the context (no %, no bar, no line): Details has it', (tester) async {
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
      expect(find.descendant(of: header, matching: find.text('${pct.round()}%')), findsNothing, reason: '${screen.runtimeType}: no %');
      expect(find.descendant(of: header, matching: find.byType(FractionallySizedBox)), findsNothing, reason: 'no line under the header: the dock has the context bar');
      if (screen is ChatScreen) {
        // One ⋯ where the team's bar stacks over the agent's header: the agent's, with the team's rows in it; the branch once.
        expect(find.byTooltip('Team options'), findsNothing);
        expect(find.byTooltip('Menu'), findsOneWidget);
        expect(find.text('feat/409-retry').evaluate().length, lessThanOrEqualTo(1), reason: 'the branch is in the team header only');
        await tester.tap(find.byTooltip('Menu'));
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('Message all'), findsOneWidget, reason: 'the team rows are in the agent menu');
        await tester.tapAt(const Offset(5, 5));
        await tester.pump(const Duration(seconds: 1));
      }
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('on a wide window the header is one row: the name sits level with the Chat | Terminal switch', (tester) async {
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
    final terminal = tester.getCenter(find.descendant(of: header, matching: find.text('Terminal')));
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
