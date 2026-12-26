import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/desktop_shell.dart' show AppShell;

import 'golden/fixtures.dart';
import 'sidebar_fold_helper.dart';

void main() {
  testWidgets('a rig row long-press list sets active only (what runs, idle too), all or fold', (tester) async {
    final store = await installFakes();
    showBarRigs = true;
    addTearDown(() => showBarRigs = false);
    tester.view.physicalSize = const Size(1280, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppScope(store: store, child: MaterialApp(home: AppShell(key: UniqueKey()))));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final rigs = fleet.feedFor(homelab).rigs;
    Iterable<String> idsOf(String rig, bool Function(Seat) f) =>
        rigs.firstWhere((r) => r.rig.name == rig).seats.where((s) => s.isAgent && f(s)).map((s) => s.logicalId);
    // Only the rig's own rows: the label under the sidebar's list.
    int shown(Iterable<String> ids) => ids.where((i) => find.text(i).evaluate().isNotEmpty).length;
    // 'six-seat-pipeline': some seats work or wait, the rest idle: all of them run, so the active view lists every one.
    final active = idsOf('six-seat-pipeline', Fleet.seatActive).toList();
    final idle = idsOf('six-seat-pipeline', (s) => !Fleet.seatActive(s)).toList();
    expect(active, isNotEmpty);
    expect(idle, isNotEmpty);
    final six = find.text('six-seat-pipeline').first;
    expect(shown(active), active.length);
    expect(shown(idle), 0, reason: 'working and watched: an idle agent is only in all');
    await chooseView(tester, six, 'Fold');
    expect(shown(active) + shown(idle), 0, reason: 'collapsed');
    await chooseView(tester, six, 'Show all');
    expect(shown(active) + shown(idle), active.length + idle.length, reason: 'all');
    await chooseView(tester, six, 'Show active only');
    expect(shown(active), active.length, reason: 'back to active: the working ones');
    expect(shown(idle), 0, reason: 'and not the idle ones');

    // 'all-idle' has no active agent: its working-and-watched view lists none of them.
    final all = idsOf('all-idle', (_) => true).toList();
    expect(shown(all), 0);

    // The view lists what runs: an agent going idle keeps its row; a stopped one leaves; with none running the rig shows collapsed.
    final f = Fleet();
    final w = Seat(rigId: 'r', logicalId: 'w', runtime: 'claude-code', activity: 'working'), q = Seat(rigId: 'r', logicalId: 'q', runtime: 'claude-code');
    final off = Seat(rigId: 'r', logicalId: 'off', runtime: 'claude-code', intentionallyStopped: true);
    expect(f.rigSeatsShown('k', [w, q, off]), [w], reason: 'active: the working one; the idle one is only in all, a stopped one in neither');
    expect(f.rigView('k', [off]), RigView.collapsed);
    f.cycleRig('k', [w, q]);
    f.cycleRig('k', [w, q]);
    expect(f.rigView('k', [w, q]), RigView.collapsed, reason: 'active > all > collapsed');
  });
}
