import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/agent_jobs.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/data/subagents.dart';
import 'package:pocket_rig/models.dart' show SeatState;
import 'package:pocket_rig/ui/app_icon.dart';
import 'package:pocket_rig/ui/kit.dart' show RuntimeGlyph;
import 'package:pocket_rig/ui/status_shape.dart';
import 'app_icon_finders.dart';
import 'package:pocket_rig/ui/theme.dart';

import 'desktop_test.dart' show pumpDesktop;
import 'golden/fixtures.dart';

void main() {
  testWidgets('sidebar: an agent row has its logo in the state colour and nothing at the right, no rig badge (the tree nests it), a row keeps 32dp',
      (tester) async {
    final handle = tester.ensureSemantics();
    final store = await installFakes();
    showLoose = true;
    await pumpDesktop(tester, store);
    for (var i = 0; i < 5 && find.text('scratch').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final sidebar = find.ancestor(of: find.text('Add project folder'), matching: find.byType(ListView));
    Finder iconIn(String name) => find.descendant(
        of: find.ancestor(of: find.descendant(of: sidebar, matching: find.text(name)).first, matching: find.byType(InkWell)).first,
        matching: find.byType(StatusIcon));
    for (final name in ['impl', 'scratch']) {
      final icon = iconIn(name);
      expect(icon, findsOneWidget, reason: name);
      expect(find.descendant(of: icon, matching: appIcon(AppIconKind.rig)), findsNothing, reason: name);
      final row = find.ancestor(of: find.descendant(of: sidebar, matching: find.text(name)).first, matching: find.byType(InkWell)).first;
      // No mark at the right: the logo is the state's colour, the state is still spoken with the row.
      expect(find.descendant(of: row, matching: find.byType(StatusShape)), findsNothing, reason: name);
      final glyph = tester.widget<RuntimeGlyph>(find.descendant(of: icon, matching: find.byType(RuntimeGlyph)));
      final status = Status.values.firstWhere((x) => find.bySemanticsLabel(RegExp('^$name, .*${x.label}')).evaluate().isNotEmpty);
      expect(glyph.color, status.color(Tokens.light), reason: '$name: the logo is the state colour (${status.label})');
      // A row with a context bar under its name is taller by the bar's line; one without stays 32.
      if (name == 'scratch') expect(tester.getSize(row).height, 32, reason: 'row height unchanged');
    }
    handle.dispose();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('sidebar icon: an 18dp slot with the logo; what an agent runs is a count on its '
      'own row, not a row under it', (tester) async {
    final store = await installFakes();
    fleet.toggleRig('r:${homelab.id}|r-conveyor', allShown: false);
    fleet.feedFor(homelab).subagents = {
      'sess-lead': [Subagent(sessionId: 'sess-lead', agentId: 'a1', description: 'Write the parser', type: 'general-purpose')],
    };
    await pumpDesktop(tester, store);
    for (var i = 0; i < 5 && find.byTooltip('1 subagent').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final sidebar = find.ancestor(of: find.text('Add project folder'), matching: find.byType(ListView));
    final lead = find.ancestor(of: find.descendant(of: sidebar, matching: find.text('lead')).first, matching: find.byType(InkWell)).first;
    final icon = find.descendant(of: lead, matching: find.byType(StatusIcon));
    expect(tester.getSize(icon), const Size(18, 18));
    expect(find.descendant(of: lead, matching: find.byType(StatusShape)), findsNothing, reason: 'an agent row has nothing at the right');
    expect(tester.widget<RuntimeGlyph>(find.descendant(of: lead, matching: find.byType(RuntimeGlyph))).color, Status.needsYou.color(Tokens.light),
        reason: 'lead waits on you: amber logo');
    // The team carries the one mark: its agents' top state, needs you winning.
    final team = find.ancestor(of: find.descendant(of: sidebar, matching: find.text('conveyor')).first, matching: find.byType(InkWell)).first;
    expect(tester.widget<StatusShape>(find.descendant(of: team, matching: find.byType(StatusShape))).status, Status.needsYou);

    // What an agent runs is a muted count on its own row: the same 32 dp row, no child row.
    expect(find.descendant(of: lead, matching: find.byTooltip('1 subagent')), findsOneWidget);
    expect(find.text('Write the parser'), findsNothing);
    // The account under the computer: its name starts at the computer name's x (the logo and bars sit in the icon's column).
    final account = tester.getTopLeft(find.descendant(of: sidebar, matching: find.text('sam')).first).dx;
    expect(account, closeTo(tester.getTopLeft(find.descendant(of: sidebar, matching: find.text('homelab')).first).dx, 0.5));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a shell an agent started is a 1-shell count on its row, not a row under it',
      (tester) async {
    final store = await installFakes();
    fleet.toggleRig('r:${homelab.id}|r-conveyor', allShown: false);
    await pumpDesktop(tester, store);
    for (var i = 0; i < 5 && find.text('impl').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final impl = fleet.feedFor(homelab).rigs.firstWhere((r) => r.rig.name == 'conveyor').seats.firstWhere((s) => s.logicalId == 'impl');
    impl.jobs = AgentJob.parse('J\t1\tS\t05:00\t0\t0\t/bin/zsh -c source /h/.claude/shell-snapshots/s.sh && eval \'sleep 99\' < /dev/null && pwd -P >| /tmp/x\n');
    fleet.toggleRig('r:${homelab.id}|r-conveyor', allShown: true);
    fleet.toggleRig('r:${homelab.id}|r-conveyor', allShown: false);
    await tester.pump(const Duration(seconds: 1));
    final sidebar = find.ancestor(of: find.text('Add project folder'), matching: find.byType(ListView));
    final agent = find.ancestor(of: find.descendant(of: sidebar, matching: find.text('impl')).first, matching: find.byType(InkWell)).first;
    expect(find.descendant(of: agent, matching: find.byTooltip('1 shell')), findsOneWidget);
    expect(find.text('sleep 99'), findsNothing, reason: 'no row of its own');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('an agent waiting on a shell is listed in the sidebar with its shell counted on its row',
      (tester) async {
    final store = await installFakes();
    await pumpDesktop(tester, store);
    final feed = fleet.feedFor(homelab);
    for (var i = 0; i < 5 && find.text('impl').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final sidebar = find.ancestor(of: find.text('Add project folder'), matching: find.byType(ListView));
    // conveyor's idle 'tests' seat runs: it is listed, idle or waiting on a shell alike.
    expect(find.descendant(of: sidebar, matching: find.text('tests')), findsOneWidget);
    final tests = feed.rigs.firstWhere((r) => r.rig.name == 'conveyor').seats.firstWhere((s) => s.logicalId == 'tests');
    tests.jobs = AgentJob.parse('J\t1\tS\t05:00\t0\t0\t/bin/zsh -c source /h/.claude/shell-snapshots/s.sh && eval \'sleep 99\' < /dev/null && pwd -P >| /tmp/x\n');
    expect(tests.state, SeatState.shell);
    fleet.toggleRig('r:${homelab.id}|r-conveyor', allShown: true);
    fleet.toggleRig('r:${homelab.id}|r-conveyor', allShown: false);
    await tester.pump(const Duration(seconds: 1));
    expect(find.descendant(of: sidebar, matching: find.text('tests')), findsOneWidget);
    expect(find.descendant(of: sidebar, matching: find.byTooltip('1 shell')), findsOneWidget, reason: 'its shell, counted on its row');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('in the sidebar the ages are a column of their own: every age ends at one x, left of the ⋯', (tester) async {
    final store = await installFakes();
    store.sidebarWidth = 480; // wide enough for the state word and the age
    await pumpDesktop(tester, store);
    for (var i = 0; i < 5 && find.text('impl').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final sidebar = find.ancestor(of: find.text('Add project folder'), matching: find.byType(ListView));
    final ages = find.descendant(of: sidebar, matching: find.byWidgetPredicate((w) => w is Text && RegExp(r'^(now|\d+[md]|(?!5h$)\d+h)$').hasMatch(w.data ?? '')));
    expect(ages, findsAtLeastNWidgets(2));
    final rights = {for (final e in ages.evaluate()) tester.getTopRight(find.byWidget(e.widget)).dx.round()};
    expect(rights.length, 1, reason: 'one column for every age: $rights');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
