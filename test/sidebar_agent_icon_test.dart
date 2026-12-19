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
  testWidgets('sidebar: an agent row has its logo in the state colour and the status icon at the right, no rig badge (the tree nests it), a row is 36dp',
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
      // The status icon is at the right end; the logo is the state's colour too.
      expect(find.descendant(of: row, matching: find.byType(StatusShape)), findsOneWidget, reason: name);
      final glyph = tester.widget<RuntimeGlyph>(find.descendant(of: icon, matching: find.byType(RuntimeGlyph)));
      final status = Status.values.firstWhere((x) => find.bySemanticsLabel(RegExp('^$name, .*${x.label}')).evaluate().isNotEmpty);
      expect(glyph.color, status.color(Tokens.light), reason: '$name: the logo is the state colour (${status.label})');
      // A row with a context bar under its name is taller by the bar's line; one without stays 32.
      if (name == 'scratch') expect(tester.getSize(row).height, 36, reason: 'an agent row is 36 (2 gap between rows)');
    }
    handle.dispose();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('sidebar icon: an 18dp slot with the logo; what an agent runs is not a row under it', (tester) async {
    final store = await installFakes();
    fleet.toggleRig('r:${homelab.id}|r-conveyor', allShown: false);
    fleet.feedFor(homelab).subagents = {
      'sess-lead': [Subagent(sessionId: 'sess-lead', agentId: 'a1', description: 'Write the parser', type: 'general-purpose')],
    };
    await pumpDesktop(tester, store);
    for (var i = 0; i < 5 && find.text('lead').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final sidebar = find.ancestor(of: find.text('Add project folder'), matching: find.byType(ListView));
    final lead = find.ancestor(of: find.descendant(of: sidebar, matching: find.text('lead')).first, matching: find.byType(InkWell)).first;
    final icon = find.descendant(of: lead, matching: find.byType(StatusIcon));
    expect(tester.getSize(icon), const Size(18, 18));
    expect(tester.widget<StatusShape>(find.descendant(of: lead, matching: find.byType(StatusShape))).status, Status.needsYou, reason: 'the status icon at the right');
    expect(tester.widget<RuntimeGlyph>(find.descendant(of: lead, matching: find.byType(RuntimeGlyph))).color, Status.needsYou.color(Tokens.light),
        reason: 'lead waits on you: amber logo');
    // The team carries the one mark: its agents' top state, needs you winning.
    final team = find.ancestor(of: find.descendant(of: sidebar, matching: find.text('conveyor')).first, matching: find.byType(InkWell)).first;
    expect(tester.widget<StatusShape>(find.descendant(of: team, matching: find.byType(StatusShape))).status, Status.needsYou);

    // What an agent runs is no part of its row: no child row either.
    expect(find.text('Write the parser'), findsNothing);
    // The account under the computer: its name starts at the computer name's x (the logo and bars sit in the icon's column).
    final account = tester.getTopLeft(find.descendant(of: sidebar, matching: find.text('sam')).first).dx;
    expect(account, closeTo(tester.getTopLeft(find.descendant(of: sidebar, matching: find.text('homelab')).first).dx, 0.5));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('an agent waiting on a shell is listed in the sidebar',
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
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
