import 'package:flutter/material.dart';
import 'package:pocket_rig/ui/project_tile.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/ui/desktop_shell.dart' show AppShell;

import 'golden/fixtures.dart';
import 'sidebar_fold_helper.dart';

void main() {
  Future<void> pump(WidgetTester tester) async {
    final store = await installFakes();
    showBarRigs = true;
    addTearDown(() => showBarRigs = false);
    tester.view.physicalSize = const Size(1280, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppScope(
        store: store,
        child: MediaQuery(
            data: const MediaQueryData(size: Size(1280, 1400)),
            child: MaterialApp(home: AppShell(key: UniqueKey())))));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('a folder row long-press list sets all, fold or active only; active lists the rigs and loose agents that '
      'run (idle ones too); with nothing running the cycle still reaches it', (tester) async {
    await pump(tester);
    // 'bars' has solo (working), duo and the six-seat rig (need you), all-idle (nothing); starts on all.
    final bars = find.text('bars').first;
    expect(find.text('all-idle'), findsOneWidget);
    await chooseView(tester, bars, 'Fold');
    expect(find.text('solo'), findsNothing, reason: 'collapsed');
    await chooseView(tester, bars, 'Show active only');
    expect(find.text('solo'), findsOneWidget);
    expect(find.text('duo'), findsOneWidget);
    expect(find.text('all-idle'), findsOneWidget, reason: 'idle is still running: going idle takes no row out of the active view');
    await chooseView(tester, bars, 'Show all');
    expect(find.text('all-idle'), findsOneWidget);

    // A folder with nothing active still cycles through active only: all, collapsed, active, all.
    final f = Fleet();
    expect(f.viewOf('k', false, start: RigView.all), RigView.all);
    f.cycle('k', false, start: RigView.all);
    expect(f.viewOf('k', false, start: RigView.all), RigView.collapsed);
    f.cycle('k', false, start: RigView.all);
    expect(f.viewOf('k', false, start: RigView.all), RigView.active, reason: 'kept with nothing active');
    f.cycle('k', false, start: RigView.all);
    expect(f.viewOf('k', false, start: RigView.all), RigView.all);
    // A rig nobody chose a view for opens folded when idle; a chosen active view stays.
    expect(f.viewOf('r', false), RigView.collapsed);
    f.setView('r', RigView.active);
    expect(f.viewOf('r', false), RigView.active);
    f.cycle('k', true, start: RigView.all);
    f.cycle('k', true, start: RigView.all);
    expect(f.viewOf('k', true, start: RigView.all), RigView.active);
  });

  testWidgets('the chevron at the right edge of a folder row cycles collapsed, active only, all; the row text starts at the icon', (tester) async {
    await pump(tester);
    expect(find.text('solo'), findsOneWidget);
    await tester.tap(find.byTooltip('bars showing all agents'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400)); // the fold's own 200 ms
    expect(find.text('solo'), findsNothing);
    expect(find.byTooltip('bars collapsed'), findsOneWidget);
    await tester.tap(find.byTooltip('bars collapsed'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400)); // the fold's own 200 ms
    expect(find.text('all-idle'), findsOneWidget, reason: 'the second view is active only: it still lists an idle rig');
    await tester.tap(find.byTooltip('bars showing active agents'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400)); // the fold's own 200 ms
    expect(find.text('all-idle'), findsOneWidget, reason: 'the third is all');
    // No fold slot: the name sits 47dp in (touch: 16 inset, 6 fill inset, 16 icon, 9 gap); the chevron is at the row's right.
    expect(tester.getTopLeft(find.text('bars').first).dx - tester.getTopLeft(find.byKey(const ValueKey('sidebar'))).dx, 47 + 22);
    final chev = tester.getCenter(find.byTooltip('bars showing all agents')).dx;
    expect(chev, greaterThan(tester.getTopLeft(find.byKey(const ValueKey('sidebar'))).dx + 200));
  });

  testWidgets('a sidebar project is its letter tile, greyed when nothing runs there', (tester) async {
    await pump(tester);
    ProjectTile tile(String name) => tester.widget<ProjectTile>(find.descendant(
        of: find.ancestor(of: find.text(name).first, matching: find.byType(InkWell)).first, matching: find.byType(ProjectTile)));
    expect(tile('bars').gone, isFalse);
    expect(tile('dotfiles').gone, isTrue, reason: 'nothing runs there: the greyed, kept folder');
  });

  testWidgets('a project lists its rigs by name: never by what they are doing or by activity', (tester) async {
    await pump(tester);
    double y(String name) => tester.getTopLeft(find.text(name).first).dy;
    expect(y('all-idle'), lessThan(y('duo')), reason: 'by name, not by status');
    expect(y('duo'), lessThan(y('six-seat-pipeline')));
    expect(y('six-seat-pipeline'), lessThan(y('solo')));
  });
}
