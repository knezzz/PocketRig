import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/theme.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/desktop_shell.dart' show AppShell, panelShows;
import 'package:pocket_rig/ui/usage_screen.dart' show UsageCard;
import 'package:pocket_rig/ui/kit.dart' show AgentRow, FoldChevron;
import 'package:pocket_rig/ui/status_shape.dart' show Status;

import 'desktop_test.dart' show pumpDesktop;
import 'golden/fixtures.dart';

/// Row heights and the first line's centre, with a mouse: plain 32; a context bar 36; a worktree line 40; both 44; the usage line 18;
/// the search field 32 (block 42). The first line (icon, name, count, age, chevron, ⋯) is centred on the name line: y 16 plain, 13
/// with a second line. A finger's rows stay 48, the first line at y 24 plain and 17 with a second line.
void main() {
  Seat seat(String rig, String id, String cwd, {double? ctx}) => Seat.fromJson({
        'rigId': rig,
        'logicalId': id,
        'canonicalSessionName': '$id@$rig',
        'runtime': 'claude-code',
        'sessionStatus': 'running',
        'cwd': cwd,
        'activityState': {'activity': 'working', 'display': 'working', 'needsInput': {'count': 0, 'reason': null}},
        'contextUsage': ctx == null ? {'availability': 'unknown'} : {'availability': 'known', 'usedPercentage': ctx},
      });

  Future<void> feedWith(WidgetTester tester) async {
    final feed = fleet.feedFor(homelab);
    const repo = '/w/app', x = '$repo/.claude/worktrees/x', y = '$repo/.claude/worktrees/y';
    feed.rigs = [
      RigWithSeats(Rig(id: 'ra', name: 'inx', nodeCount: 3, runningCount: 3, attentionCount: 0, status: 'running'), [
        seat('inx', 'plain', x),
        seat('inx', 'bar', x, ctx: 30),
        seat('inx', 'away', y, ctx: 40), // in another worktree than its rig: a second line AND a context bar
      ]),
    ];
    // ignore: invalid_use_of_protected_member
    feed.notifyListeners();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('the Mac sidebar has no usage card of its own: Settings sits right under the list, and the usage bar is the top one', (tester) async {
    final store = await installFakes();
    panelShows.value = null;
    await pumpDesktop(tester, store);
    final sidebar = find.byKey(const ValueKey('sidebar'));
    expect(find.descendant(of: sidebar, matching: find.byType(UsageCard)), findsNothing);
    expect(find.descendant(of: sidebar, matching: find.text('Settings')), findsOneWidget);
    expect(find.descendant(of: sidebar, matching: find.textContaining('5-hour limit')), findsNothing);
  });

  testWidgets('mouse: heights 32 / 36 / 40 / 44, the first line centred on the name line (16, or 13 with a second line)', (tester) async {
    final store = await installFakes();
    panelShows.value = null;
    await pumpDesktop(tester, store);
    await feedWith(tester);
    final sidebar = find.byKey(const ValueKey('sidebar'));
    Finder row(String t) => find.ancestor(of: find.descendant(of: sidebar, matching: find.text(t, findRichText: true)).first, matching: find.byType(InkWell)).first;
    double h(String t) => tester.getSize(row(t)).height;
    double nameY(String t) => tester.getCenter(find.descendant(of: sidebar, matching: find.text(t, findRichText: true)).first).dy - tester.getTopLeft(row(t)).dy;
    expect(h('Home'), 32, reason: 'a plain row');
    expect(nameY('Home'), closeTo(16, 0.6));
    expect(h('plain'), 44, reason: 'an agent row: two lines, 44');
    expect(nameY('plain'), closeTo(15, 0.6), reason: 'the first of two lines');
    expect(h('bar'), 44, reason: 'a context value adds no bar: still two lines');
    expect(nameY('bar'), closeTo(15, 0.6));
    expect(find.descendant(of: row('plain'), matching: find.text('Claude')), findsOneWidget, reason: 'line 2 is the model, or the runtime word when none is known; no session');
    // The model line is 11 px, bold, and its whole line box (descenders too) fits the 14 px second line, not cut at the bottom.
    final model = find.descendant(of: row('plain'), matching: find.text('Claude'));
    final style = tester.widget<Text>(model).style!;
    expect([style.fontSize, style.fontWeight], [11, FontWeight.w600]);
    expect(tester.getSize(model).height, lessThanOrEqualTo(14), reason: 'line box 11 x 1.2 = 13.2');
    expect(h('inx'), 40, reason: 'a rig in a worktree: the worktree line');
    expect(nameY('inx'), closeTo(13, 0.6));
    expect(h('away'), 44, reason: 'an agent with a worktree line');
    expect(nameY('away'), closeTo(15, 0.6));
    // The icon, the age and the chevron are centred on the same line as the name.
    final rigRow = tester.getTopLeft(row('inx'));
    expect(tester.getCenter(find.descendant(of: row('inx'), matching: find.byType(FoldChevron))).dy - rigRow.dy, closeTo(13, 0.6), reason: 'the team\'s fold chevron');
    // The search field is 32 inside a 42 block.
    final search = find.ancestor(of: find.text('Search'), matching: find.byType(InkWell)).first;
    expect(tester.getSize(search).height, 32);
    // The wt line: glyph then name, from the label column; no line in the main checkout (the fixtures' conveyor is in app's main).
    expect(find.descendant(of: sidebar, matching: find.text('x')), findsOneWidget, reason: 'the rig\'s worktree');
    expect(find.descendant(of: sidebar, matching: find.text('y')), findsNothing, reason: 'an agent row has no worktree line: line 2 is the model');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a row that waits on you shows the model and keeps its ask in the hover tooltip and for the screen reader', (tester) async {
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: const [Tokens.dark]),
        home: Scaffold(body: AgentRow(depth: 0, name: 'lead', status: Status.needsYou, runtime: 'claude-code', model: 'Opus 5.5', askHint: 'Run npm test?', onTap: () {}))));
    expect(find.text('Opus 5.5'), findsOneWidget);
    expect(find.text('Run npm test?'), findsNothing, reason: 'the visible second line is the model only');
    expect(find.byTooltip('Run npm test?'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Run npm test\\?')), findsOneWidget);
    handle.dispose();
  });

  testWidgets('which rows get the worktree line: a rig, loose agent and shell in a worktree; not the main checkout, not an agent in its rig\'s worktree', (tester) async {
    final store = await installFakes();
    panelShows.value = null;
    showLoose = true;
    await pumpDesktop(tester, store);
    final feed = fleet.feedFor(homelab);
    const repo = '/w/app', x = '$repo/.claude/worktrees/x';
    feed.rigs = [
      RigWithSeats(Rig(id: 'rm', name: 'inmain', nodeCount: 1, runningCount: 1, attentionCount: 0, status: 'running'), [seat('inmain', 'm1', repo)]),
      RigWithSeats(Rig(id: 'rw', name: 'inwt', nodeCount: 1, runningCount: 1, attentionCount: 0, status: 'running'), [seat('inwt', 'w1', x)]),
    ];
    // ignore: invalid_use_of_protected_member
    feed.notifyListeners();
    await tester.pump(const Duration(milliseconds: 400));
    final sidebar = find.byKey(const ValueKey('sidebar'));
    Finder row(String t) => find.ancestor(of: find.descendant(of: sidebar, matching: find.text(t, findRichText: true)).first, matching: find.byType(InkWell)).first;
    expect(tester.getSize(row('inmain')).height, 32, reason: 'a rig in the main checkout: no line');
    expect(tester.getSize(row('inwt')).height, 40, reason: 'a rig in a worktree: the line');
    expect(find.descendant(of: row('inwt'), matching: find.text('x')), findsOneWidget);
    expect(tester.getSize(row('w1')).height, greaterThanOrEqualTo(32));
    expect(find.descendant(of: row('w1'), matching: find.text('x')), findsNothing, reason: 'an agent in its rig\'s own worktree: no line');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('touch: rows stay 48, the first line at y 24 plain and 17 with a second line', (tester) async {
    final store = await installFakes();
    panelShows.value = null;
    await tester.binding.setSurfaceSize(const Size(390, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    isDesktop = false;
    await tester.pumpWidget(AppScope(store: store, child: MaterialApp(theme: buildTheme(Tokens.light, Brightness.light), home: AppShell(key: UniqueKey()))));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await feedWith(tester);
    await openDrawer(tester);
    final drawer = find.byType(Drawer);
    Finder row(String t) => find.ancestor(of: find.descendant(of: drawer, matching: find.text(t, findRichText: true)).first, matching: find.byType(InkWell)).first;
    double nameY(String t) => tester.getCenter(find.descendant(of: drawer, matching: find.text(t, findRichText: true)).first).dy - tester.getTopLeft(row(t)).dy;
    for (final t in ['Home', 'plain', 'bar', 'inx', 'away']) {
      expect(tester.getSize(row(t)).height, 48, reason: t);
    }
    expect(nameY('Home'), closeTo(24, 0.6));
    expect(nameY('plain'), closeTo(17, 0.6), reason: 'an agent row has the model under its name');
    expect(nameY('bar'), closeTo(17, 0.6));
    expect(nameY('inx'), closeTo(17, 0.6));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

}
