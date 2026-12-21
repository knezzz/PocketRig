import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/action_rows.dart' show ActionRows;
import 'package:pocket_rig/ui/rig/rig_actions.dart' show rigActionRows;
import 'package:pocket_rig/ui/team_view_button.dart';
import 'package:pocket_rig/ui/theme.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/models.dart';

import 'golden/fixtures.dart';

void main() {
  List<Seat> seats() => [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];

  test('the three views: the main agent is listed in all of them, the only child when collapsed', () {
    final f = Fleet();
    final all = seats();
    final main = all.firstWhere((s) => s.logicalId == 'lead')..isMain = true;
    f.setView('k', RigView.collapsed);
    expect(f.rigSeatsShown('k', all), [main]);
    f.setView('k', RigView.active);
    final idle = Seat(rigId: 'r', logicalId: 'idler', runtime: 'claude-code', activity: 'idle');
    final working = Seat(rigId: 'r', logicalId: 'worker', runtime: 'claude-code', activity: 'working');
    final both = [...all, idle, working];
    expect(f.rigSeatsShown('k', both), contains(main));
    expect(f.rigSeatsShown('k', both), contains(working));
    expect(f.rigSeatsShown('k', both), isNot(contains(idle)), reason: 'working and watched: an idle agent is only in all');
    expect(f.rigSeatsShown('k', both).every((s) => s.isMain || Fleet.stateActive(s.state) || s.waitingSubagents > 0), isTrue);
    f.setView('k', RigView.all);
    expect(f.rigSeatsShown('k', both), contains(idle));
    f.setView('k', RigView.active);
    f.setView('k', RigView.all);
    expect(f.rigSeatsShown('k', all), all);
    // A team with no main agent: collapsed lists nothing, as before.
    for (final s in all) {
      s.isMain = false;
    }
    f.setView('k', RigView.collapsed);
    expect(f.rigSeatsShown('k', all), isEmpty);
  });

  test('a pick is handed to saveViews and comes back through loadViews; an unknown name is dropped', () {
    final a = Fleet();
    Map<String, String>? saved;
    a.saveViews = (v) => saved = v;
    a.cycle('r:h|1', true); // active -> all
    a.setView('r:h|2', RigView.collapsed);
    expect(saved, {'r:h|1': 'all', 'r:h|2': 'collapsed'});
    final b = Fleet()..loadViews({...saved!, 'r:h|3': 'nonsense'});
    expect(b.viewOf('r:h|1', true), RigView.all);
    expect(b.viewOf('r:h|2', true), RigView.collapsed);
    expect(b.viewOf('r:h|3', true), RigView.active, reason: 'unknown name: the default');
  });

  testWidgets('the team view button: 44 px for a finger, a tap cycles, a screen reader hears the state', (tester) async {
    var view = RigView.collapsed;
    await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        home: StatefulBuilder(
            builder: (context, set) => Scaffold(
                body: Center(
                    child: TeamViewButton(
                        name: 'conveyor', view: view, onTap: () => set(() => view = RigView.values[(view.index + 1) % 3])))))));
    expect(tester.getSize(find.byType(TeamViewButton)), const Size(44, 44));
    expect(find.bySemanticsLabel('conveyor showing the main agent only'), findsOneWidget);
    await tester.tap(find.byType(TeamViewButton));
    await tester.pump();
    expect(find.bySemanticsLabel('conveyor showing working and watched agents'), findsOneWidget);
    await tester.tap(find.byType(TeamViewButton));
    await tester.pump();
    expect(find.bySemanticsLabel('conveyor showing all agents'), findsOneWidget);
    await tester.tap(find.byType(TeamViewButton));
    await tester.pump();
    expect(view, RigView.collapsed, reason: 'wraps');
    expect([for (final v in RigView.values) TeamViewButton.filled(v)], [1, 2, 3]);
  });

  testWidgets('a team\'s ⋯ list (the team page header, the palette, the sidebar) has Start in another worktree, not only the project page', (tester) async {
    await installFakes();
    final all = seats();
    late ActionRows rows;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      rows = rigActionRows(context, rigFromFixture('r-conveyor'), all, projectName: 'app');
      return const SizedBox();
    })));
    expect([for (final r in rows.items) r.$2], contains('Start in another worktree…'));
  });
}
