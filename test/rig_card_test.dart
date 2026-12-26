import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/theme.dart' show Tokens;
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/ui/answer_bar.dart';
import 'package:pocket_rig/ui/tab_strip.dart';
import 'package:pocket_rig/ui/kit.dart';
import 'package:pocket_rig/ui/chat_screen.dart' show ChatScreen;
import 'package:pocket_rig/ui/project_files.dart' show ProjectFilesScreen;
import 'package:pocket_rig/ui/project_screen.dart';
import 'package:pocket_rig/ui/rig_screen.dart' show RigScreen;
import 'package:pocket_rig/ui/seat_leaf.dart' show SeatLeaf;
import 'package:pocket_rig/data/fleet.dart' show fleet;
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/ui/desktop_menu.dart' show trackMenuAnchor;
import 'package:pocket_rig/ui/spec_screen.dart';
import 'package:pocket_rig/ui/status_shape.dart';
import 'package:pocket_rig/ui/terminal_screen.dart' show TerminalScreen;
import 'package:pocket_rig/ui/chat/rig_chat_pager.dart' show RigChatPager;
import 'package:pocket_rig/ui/tiles_screen.dart' show TilesScreen;

import 'app_icon_finders.dart';
import 'package:pocket_rig/ui/app_icon.dart';
import 'package:pocket_rig/ui/team_view_button.dart';import 'golden/fixtures.dart';

Future<void> _open(WidgetTester tester, {String path = app, bool loose = false}) async {
  final store = await installFakes();
  showLoose = loose;
  SshExec.debugConnect = (h) async => SshExec.fake(fakeShell);
  addTearDown(() => SshExec.debugConnect = null);
  await tester.pumpWidget(MaterialApp(home: phone(store, ProjectScreen(path: path))));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}

/// The page's own vertical list (the tab strip above it scrolls sideways).
final _list = find.byWidgetPredicate((w) => w is Scrollable && w.axis == Axis.vertical).first;

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

Future<void> _tab(WidgetTester tester, String label) async {
  await tester.tap(find.descendant(of: find.byType(TabStrip<int>), matching: find.text(label)));
  await tester.pump();
}

/// Scrolls the project's one list until [f] is built and on screen.
Future<void> _show(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(f, 200, scrollable: _list);
  await tester.pump();
}

void main() {
  testWidgets('each tab shows its own section and bottom bar', (tester) async {
    await _open(tester);
    expect(find.byType(TabStrip<int>), findsOneWidget);
    expect(find.textContaining('2 worktrees'), findsOneWidget, reason: 'the header counts the worktrees');
    // Overview: needs you, and Files as one row; no sections of the other tabs.
    expect(find.text('Needs you · 2'), findsOneWidget);
    // The count tiles use the one tally; a tap goes to Agents. Code lists the worktrees, with a jump.
    expect(find.text('Running'), findsOneWidget);
    for (final t in ['teams', 'agents', 'need you', 'working']) {
      expect(find.bySemanticsLabel(RegExp('^\\d+ $t\$')), findsOneWidget, reason: t);
    }
    expect(find.text('All agents ›'), findsOneWidget);
    await _show(tester, find.text('Code'));
    expect(find.text('Code'), findsOneWidget);
    expect(find.text('Worktrees ›'), findsOneWidget);
    expect(find.text('Shell here'), findsNothing, reason: 'no bottom bar: the project ⋯ has it');
    expect(find.text('New agent'), findsNothing);
    expect(find.text('By worktree'), findsNothing);
    await _show(tester, find.text('Files'));
    expect(find.text('Files'), findsOneWidget);
    expect(find.textContaining('Team files ·'), findsNothing);
    // The fixture's shell has no `gh`, so there is no pull request section to show.
    expect(find.textContaining('Pull requests'), findsNothing);

    await _show(tester, find.text('Worktrees ›'));
    await tester.tap(find.text('Worktrees ›'));
    await tester.pump();
    await tester.drag(_list, const Offset(0, 3000)); // the list keeps its offset
    await tester.pump();
    expect(find.text('By worktree'), findsOneWidget, reason: 'the Code jump opens the Worktrees tab');
    await _tab(tester, 'Overview');
    await tester.drag(_list, const Offset(0, 2000));
    await tester.pump();
    await tester.tap(find.text('All agents ›'));
    await tester.pump();
    expect(find.textContaining('Teams ·'), findsOneWidget, reason: 'the jump opens the Agents tab');
    expect(find.text('Needs you · 2'), findsNothing);
    expect(find.text('New agent'), findsNothing);

    await _tab(tester, 'Worktrees');
    for (final label in ['By worktree', 'Main checkout', 'flaky-ci']) {
      await _show(tester, find.text(label));
      expect(find.text(label), findsOneWidget, reason: label);
    }
    await _show(tester, find.text('New worktree'));
    expect(find.text('New worktree'), findsOneWidget, reason: 'the dashed row ends the list (X1)');
    expect(find.descendant(of: find.byType(SeatLeaf), matching: appIcon(AppIconKind.rig)), findsNothing,
        reason: 'a seat on the Worktrees tab has no hub badge, as on the rig page and in the sidebar');

    await _tab(tester, 'Team files');
    await _show(tester, find.text('Team files · 3'));
    expect(find.textContaining('team folder'), findsNothing);
    await _close(tester);
  });

  testWidgets('Files opens its own screen', (tester) async {
    await _open(tester);
    await _show(tester, find.text('Files'));
    await tester.tap(find.text('Files'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ProjectFilesScreen), findsOneWidget);
    await _close(tester);
  });

  testWidgets('needs you answers a permission inline and sends a question to its seat', (tester) async {
    await _open(tester);
    // lead asks to run a command: Deny · Allow right on the row; review asked a question: Answer.
    final lead = find.ancestor(of: find.text('lead · conveyor'), matching: find.byType(InkWell)).first;
    expect(find.descendant(of: lead, matching: find.byType(AnswerBar)), findsOneWidget);
    expect(find.descendant(of: lead, matching: find.textContaining('npm run test:integration')), findsOneWidget);
    final review = find.ancestor(of: find.text('review · conveyor'), matching: find.byType(InkWell)).first;
    expect(find.descendant(of: review, matching: find.byType(AnswerBar)), findsNothing);
    expect(find.descendant(of: review, matching: find.text('Answer')), findsOneWidget);
    // The section is outlined in the accent.
    final card = find.ancestor(of: find.text('lead · conveyor'), matching: find.byType(BorderedList)).first;
    expect(tester.widget<BorderedList>(card).borderColor, isNotNull);
    await _close(tester);
  });

  testWidgets('a team is a tile with the one mark and a chip per agent in its state colour; the tile opens the running team\'s '
      'details, never its tiles', (tester) async {
    await _open(tester);
    await _tab(tester, 'Agents');
    final tile = find.byKey(const ValueKey('team-tile:r-conveyor'));
    await _show(tester, tile);
    Finder inTile(Finder f) => find.descendant(of: tile, matching: f);
    expect(tester.widget<StatusShape>(inTile(find.byType(StatusShape))).status, Status.needsYou, reason: 'one mark');
    expect(inTile(find.text('2')), findsOneWidget);
    expect(inTile(find.text('homelab')), findsOneWidget, reason: 'the computer');
    expect(inTile(find.textContaining('app')), findsNothing, reason: 'no project name');
    final seats = fleet.feedFor(homelab).rigs.firstWhere((r) => r.rig.id == 'r-conveyor').seats.where((s) => s.isAgent).toList();
    for (final s in seats) {
      final chip = find.bySemanticsLabel('${s.logicalId}, ${Status.of(s.state).label}');
      expect(chip, findsOneWidget, reason: s.logicalId);
      expect(tester.widget<Text>(inTile(find.text(s.logicalId))).style!.color, Status.of(s.state).color(Tokens.light));
      expect(inTile(find.byTooltip(Status.of(s.state).label)), findsWidgets, reason: 'the word on hover');
    }
    // The sidebar's order: by name, whatever each is doing.
    final xs = [for (final n in ['impl', 'lead', 'review', 'tests']) tester.getTopLeft(inTile(find.text(n))).dx];
    expect(xs, [...xs]..sort());
    // An idle chip's wash is grey over the surface, not over the amber of its tile.
    final wash = tester.widget<Material>(find.ancestor(of: inTile(find.text('tests')), matching: find.byType(Material)).first).color;
    expect(wash, Color.alphaBlend(Status.idle.color(Tokens.light).withValues(alpha: 0.16), Tokens.light.surface));
    expect(find.byType(SeatLeaf), findsNothing, reason: 'a team\'s agents are only its chips');
    await tester.tap(inTile(find.text('conveyor')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(RigScreen), findsOneWidget, reason: 'the phone opens a running team as its details');
    expect(find.byType(RigChatPager), findsNothing);
    expect(find.byType(TilesScreen), findsNothing);
    await _close(tester);
  });

  testWidgets('at 320 wide the chips wrap inside their tile and nothing overflows', (tester) async {
    tester.view.physicalSize = const Size(320, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _open(tester, loose: true);
    await _tab(tester, 'Agents');
    final tile = find.byKey(const ValueKey('team-tile:r-conveyor'));
    await _show(tester, tile);
    for (final name in ['lead', 'review', 'impl', 'tests']) {
      final chip = tester.getRect(find.descendant(of: tile, matching: find.text(name)));
      expect(chip.right, lessThan(tester.getRect(tile).right), reason: name);
    }
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('the keyboard\'s menu key and Shift+F10 on a focused tile open the team menu', (tester) async {
    await _open(tester);
    await _tab(tester, 'Agents');
    final tile = find.byKey(const ValueKey('team-tile:r-conveyor'));
    await _show(tester, tile);
    for (final keys in [
      [LogicalKeyboardKey.contextMenu],
      [LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.f10],
    ]) {
      Focus.of(tester.element(find.descendant(of: tile, matching: find.text('homelab')))).requestFocus();
      await tester.pump();
      for (final k in keys) {
        await tester.sendKeyDownEvent(k);
      }
      for (final k in keys.reversed) {
        await tester.sendKeyUpEvent(k);
      }
      await tester.pumpAndSettle();
      expect(find.text('Stop team…'), findsOneWidget, reason: '$keys');
      await tester.tapAt(const Offset(200, 20)); // the scrim
      await tester.pumpAndSettle();
    }
    await _close(tester);
  });

  testWidgets('on the Mac the team menu from the keyboard sits under the tile\'s name row; a right click keeps the pointer',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    trackMenuAnchor();
    await _open(tester);
    await _tab(tester, 'Agents');
    final tile = find.byKey(const ValueKey('team-tile:r-conveyor'));
    await _show(tester, tile);
    final item = find.byType(MenuItemButton).first;

    await tester.tapAt(const Offset(5, 880)); // the mouse was somewhere else
    Focus.of(tester.element(find.descendant(of: tile, matching: find.text('homelab')))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    final box = tester.getRect(tile);
    // 5: the menu's padding and border. 8 + 32: the tile's top padding and name row.
    expect(tester.getRect(item).top - 5, closeTo(box.top + 8 + 32 + 4, 2));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    final at = box.bottomLeft + const Offset(30, -10);
    final mouse = await tester.startGesture(at, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await mouse.up();
    await tester.pumpAndSettle();
    expect(tester.getRect(item).left - 5, closeTo(at.dx, 2));
    expect(tester.getRect(item).top - 5, closeTo(at.dy, 2));
    await _close(tester);
  });

  testWidgets('a chip opens its agent, not the team', (tester) async {
    await _open(tester);
    await _tab(tester, 'Agents');
    final tile = find.byKey(const ValueKey('team-tile:r-conveyor'));
    await _show(tester, tile);
    await tester.tap(find.descendant(of: tile, matching: find.text('lead')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.widget<ChatScreen>(find.byType(ChatScreen)).seat.logicalId, 'lead');
    expect(find.byType(RigScreen), findsNothing);
    await _close(tester);
  });

  testWidgets('stopped teams are one folded line that opens on tap; agents outside a team follow, tinted, with nothing at the right',
      (tester) async {
    // A stopped team in this folder (the fixtures keep theirs in another).
    rigs.add({'rigId': 'r-old', 'name': 'legacy-sync', 'nodeCount': 1, 'runningCount': 0, 'attentionCount': 0, 'status': 'stopped'});
    nodes['r-old'] = [{...nodes['r-conveyor']!.last, 'nodeId': 'n-old', 'rigId': 'r-old', 'rigName': 'legacy-sync'}];
    tester.view.physicalSize = const Size(320, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() {
      rigs.removeLast();
      nodes.remove('r-old');
    });
    await _open(tester, loose: true);
    await _tab(tester, 'Agents');
    final stopped = find.text('Stopped · 1');
    await _show(tester, stopped);
    expect(find.text('Restore'), findsNothing, reason: 'folded');
    await tester.tap(stopped);
    await tester.pump();
    await _show(tester, find.text('Restore').first);
    expect(find.text('Restore'), findsWidgets);
    expect(tester.widget<Text>(find.text('legacy-sync')).maxLines, 1);
    expect(tester.widget<Text>(find.text('no snapshot')).maxLines, 1);

    await _show(tester, find.textContaining('Agents ·'));
    await _show(tester, find.text('scratch'));
    final row = find.ancestor(of: find.text('scratch'), matching: find.byType(RowTile)).first;
    expect(find.descendant(of: row, matching: find.byType(StatusShape)), findsNothing);
    final icon = tester.widget<StatusIcon>(find.descendant(of: row, matching: find.byType(StatusIcon)));
    expect(icon.tint, Status.needsYou.color(Tokens.light));
    expect(icon.word, 'Needs you');
    expect(find.textContaining('no team'), findsNothing);
    await _close(tester);
  });

  testWidgets('the rig ⋯ has Stop as a red button, and no Delete while it runs; Stop asks with the shared stop sheet', (tester) async {
    await _open(tester);
    await _tab(tester, 'Agents');
    await _show(tester, find.textContaining('Teams ·'));
    await tester.longPress(find.byWidgetPredicate((w) => w is Text && w.data == 'conveyor').first);
    await tester.pumpAndSettle();
    expect(find.text('Snapshot'), findsOneWidget);
    final b = tester.widget<OutlinedButton>(find.ancestor(of: find.text('Stop team…'), matching: find.byWidgetPredicate((w) => w is OutlinedButton)));
    expect(b.style?.foregroundColor?.resolve({}), Tokens.light.kill);
    expect(find.text('Delete team…'), findsNothing);
    await tester.tap(find.text('Stop team…'));
    await tester.pumpAndSettle();
    expect(find.text('Stop conveyor?'), findsOneWidget);
    expect(find.text('Take a snapshot first'), findsOneWidget);
    expect(find.text('Stop team'), findsOneWidget);
    final box = tester.widget<CheckboxListTile>(find.byType(CheckboxListTile));
    expect(box.value, isTrue, reason: 'snapshot first is on by default');
    await _close(tester);
  });

  testWidgets('a long press on a rig row, and a right click on a worktree header, open the same lists as their ⋯',
      (tester) async {
    await _open(tester);
    await _tab(tester, 'Agents');
    await _show(tester, find.textContaining('Teams ·'));
    await tester.longPress(find.byWidgetPredicate((w) => w is Text && w.data == 'conveyor').first);
    await tester.pumpAndSettle();
    expect(find.text('Stop team…'), findsOneWidget);
    expect(find.text('Rename…'), findsOneWidget);
    await tester.tapAt(const Offset(200, 20)); // the scrim
    await tester.pumpAndSettle();

    await _tab(tester, 'Worktrees');
    await _show(tester, find.text('flaky-ci'));
    final at = tester.getCenter(find.text('flaky-ci'));
    final mouse = await tester.startGesture(at, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await mouse.up();
    await tester.pumpAndSettle();
    expect(find.text('Delete worktree…'), findsOneWidget);
    expect(find.text('Start a team here…'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('a worktree ⋯ starts a rig there from the chosen spec', (tester) async {
    await _open(tester);
    await _tab(tester, 'Worktrees');
    await _show(tester, find.text('flaky-ci'));
    await tester.tap(find.byTooltip('Worktree actions').last);
    await tester.pumpAndSettle();
    expect(find.text('Delete worktree…'), findsOneWidget);
    await tester.tap(find.text('Start a team here…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('conveyor').last); // in the picker, over the rig row
    await tester.pumpAndSettle();
    final screen = tester.widget<SpecScreen>(find.byType(SpecScreen));
    expect(screen.cwd, '$app/.claude/worktrees/flaky-ci');
    expect(screen.rigName, 'conveyor-flaky-ci');
    await _close(tester);
  });

  testWidgets('the worktree header ⋯ sits in the rig rows\' right column, the hairline filling up to it',
      (tester) async {
    await _open(tester);
    await _tab(tester, 'Worktrees');
    final head = find.byTooltip('Worktree actions').first;
    final rig = find.byType(TeamViewButton).first;
    expect(tester.getRect(head).right, closeTo(tester.getRect(rig).right, 2.5), reason: 'its ⋯ ends where the team rows\' view button does');
    final rule = find.descendant(
        of: find.ancestor(of: head, matching: find.byType(InkWell)).first, matching: find.byType(Divider));
    expect(tester.getRect(rule.first).right, closeTo(tester.getRect(head).left - 8, 2.5),
        reason: '8dp before the ⋯ (its tap box has a little padding)');
  });

  testWidgets('a worktree card header shows branch and push state, and opens the worktree', (tester) async {
    await _open(tester);
    await _tab(tester, 'Worktrees');
    expect(find.text('3 changed · 2 to push · feat/409-retry · no PR'), findsOneWidget);
    await _show(tester, find.text('flaky-ci'));
    expect(find.textContaining(' · fix/flaky-ci'), findsOneWidget);
    await tester.tap(find.text('flaky-ci'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(WorktreeScreen), findsOneWidget);
    await _close(tester);
  });

  testWidgets('an agent outside a rig sits in its worktree card, with no Adopt… button', (tester) async {
    await _open(tester, loose: true);
    await _tab(tester, 'Worktrees');
    // scratch is also in Needs you (its hook says it waits); its worktree card row is the last.
    await _show(tester, find.text('scratch').last);
    final row = find.ancestor(of: find.text('scratch').last, matching: find.byType(RowTile)).first;
    expect(find.descendant(of: row, matching: find.text('Adopt…')), findsNothing);
    // The single-agent icon carries its status instead; Adopt stays on the agent's own screen.
    expect(find.descendant(of: row, matching: agentIcon()), findsOneWidget);
    await _close(tester);
  });

  testWidgets('spec rows open the spec; the project ⋯ has GitHub, the spec folder and nothing else here',
      (tester) async {
    await _open(tester);
    await tester.tap(find.byTooltip('Project options'));
    await tester.pumpAndSettle();
    final labels = ['New agent', 'Shell here', 'New worktree…', 'Open on GitHub'];
    for (final l in labels) {
      expect(find.text(l), findsOneWidget, reason: l);
    }
    expect(tester.getTopLeft(find.text('New agent')).dy, lessThan(tester.getTopLeft(find.text('Shell here')).dy),
        reason: 'New agent is the first row');
    expect(find.text('Connect team file folder…'), findsOneWidget);
    expect(find.text('Remove from list'), findsOneWidget, reason: 'every folder has it, pinned or not');
    await tester.tapAt(const Offset(200, 60)); // dismiss
    await tester.pumpAndSettle();
    await _tab(tester, 'Team files');
    await _show(tester, find.textContaining('rigs/release'));
    expect(find.text('Open'), findsNothing, reason: 'no Open button: the whole row opens');
    final live = find.byWidgetPredicate((w) => w is Pill && w.text.startsWith('running as')).first;
    final row = find.ancestor(of: live, matching: find.byType(RowTile)).first;
    final name = find.descendant(of: row, matching: find.byType(Text)).first;
    expect(tester.getTopLeft(live).dx, tester.getTopLeft(name).dx, reason: 'in the text column');
    expect(tester.getTopLeft(live).dy, greaterThan(tester.getBottomLeft(name).dy), reason: 'the status pill is on its own line');
    await tester.tap(find.textContaining('rigs/release'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SpecScreen), findsOneWidget);
    await _close(tester);
  });

  testWidgets('Shell opens a terminal in the folder', (tester) async {
    await _open(tester);
    await tester.tap(find.byTooltip('Project options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shell here'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(TerminalScreen), findsOneWidget);
    await _close(tester);
  });
}
