import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart' show fleet;
import 'package:pocket_rig/ui/dashboard_screen.dart';
import 'package:pocket_rig/ui/project_tally.dart' show hostActiveCounts;
import 'package:pocket_rig/ui/kit.dart' show AgentRow;
import 'package:pocket_rig/ui/rigs_home.dart' show RigsHome;
import 'package:pocket_rig/ui/status_shape.dart' show Status;

import 'desktop_test.dart' show pumpDesktop;
import 'golden/fixtures.dart';

void main() {
  Future<void> open(WidgetTester tester, double width, {VoidCallback? onRigsHome, void Function()? before}) async {
    await tester.binding.setSurfaceSize(Size(width, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = await installFakes();
    before?.call();
    await tester.pumpWidget(MaterialApp(home: phone(store, DashboardScreen(onRigsHome: onRigsHome), root: true, width: width, height: 1200)));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  List<String> names(WidgetTester tester) => [for (final r in tester.widgetList<AgentRow>(find.byType(AgentRow))) r.name];

  testWidgets('every running agent on every host, in one fixed order (by name, never by status); where each runs; the limits per host', (tester) async {
    await open(tester, 1280);
    expect(names(tester), ['attacker', 'impl', 'impl', 'lead', 'lead', 'review', 'tests'], reason: 'by name, whatever each is doing; an idle one keeps its row while it runs');
    // Need you: the sidebar badge's number (the two agents and the daemon's action item), not a recount of the rows.
    expect(find.text('7 agents on 2 computers · 3 need you'), findsOneWidget);
    expect(hostActiveCounts(homelab).needs, 3);
    expect(tester.widget<AgentRow>(find.byType(AgentRow).first).place, (project: 'app', team: 'adversarial-review', computer: 'homelab'));
    expect(find.text(' › conveyor · homelab'), findsWidgets);
    expect(find.text('Claude 5h'), findsOneWidget, reason: 'from /api/provider/status');
    expect(find.text('71%'), findsOneWidget);
    expect(find.text('No usage reading'), findsOneWidget, reason: 'the offline host says so, no 0%');
    expect(find.text('macbook is offline: its agents are not listed'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the phone: where each runs too, the first 6, then + N more opening the Rigs home', (tester) async {
    var home = 0;
    // Four more working agents on conveyor: eleven running.
    await open(tester, 390, onRigsHome: () => home++, before: () => archivedNodes['r-conveyor'] = [
      ...nodes['r-conveyor']!,
      for (final n in ['w1', 'w2', 'w3', 'w4'])
        {...nodes['r-adv']!.first, 'rigId': 'r-conveyor', 'rigName': 'conveyor', 'logicalId': n, 'nodeId': 'n-conveyor-$n', 'canonicalSessionName': '$n@conveyor'},
    ]);
    expect(find.text('11 agents · 3 need you'), findsOneWidget);
    expect(names(tester), ['attacker', 'impl', 'impl', 'lead', 'lead', 'review', '+ 5 more · Teams']);
    expect(tester.widget<AgentRow>(find.byType(AgentRow).first).place?.computer, 'homelab');
    await tester.tap(find.text('+ 5 more · Teams'));
    expect(home, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a host that goes offline: its last lists are not shown or counted, its note says so', (tester) async {
    await open(tester, 1280);
    expect(names(tester), hasLength(7));
    homelabDown = true;
    await fleet.feedFor(homelab).refresh();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(fleet.feedFor(homelab).rigs, isNotEmpty, reason: 'the failed poll kept the last lists (the case)');
    expect(names(tester), isEmpty);
    expect(find.text('No agents'), findsOneWidget);
    expect(find.text('0 agents on 2 computers'), findsOneWidget, reason: 'no agents and no need you from the offline host');
    expect(find.text('homelab is offline: its agents are not listed'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('desktop: the sidebar\'s Dashboard row opens it in the content panel, and its + N more goes to the Rigs home', (tester) async {
    final store = await installFakes();
    await pumpDesktop(tester, store);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Dashboard'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(DashboardScreen), findsOneWidget);
    expect(find.text('Add project folder'), findsWidgets, reason: 'the sidebar is still there');
    tester.widget<DashboardScreen>(find.byType(DashboardScreen)).onRigsHome!();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(RigsHome), findsOneWidget, reason: 'the Rigs home opened');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('short of room the place goes under the name; there the project is cut first, then dropped, then the team', (tester) async {
    Future<void> at(double width, {String? team = 'conveyor'}) => tester.pumpWidget(MaterialApp(
        home: Material(
            child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                    width: width,
                    child: AgentRow(name: 'lead', status: Status.working, place: (project: 'a-long-project-name', team: team, computer: 'homelab')))))));
    // Narrower than the whole text wants: it is drawn with an ellipsis.
    bool cut(String s) {
      final line = tester.renderObject<RenderParagraph>(find.descendant(of: find.text(s), matching: find.byType(RichText)));
      return line.size.width < line.getMaxIntrinsicWidth(double.infinity) - 0.5;
    }
    await at(900);
    expect([cut('a-long-project-name'), cut(' › conveyor · homelab')], [false, false]);
    double top(String t) => tester.getTopLeft(find.text(t)).dy;
    expect(top(' › conveyor · homelab'), lessThan(top('lead') + 10), reason: 'all on one line');
    await at(345);
    expect(top(' › conveyor · homelab'), greaterThan(top('lead') + 10), reason: 'under the name');
    expect([cut('a-long-project-name'), cut(' › conveyor · homelab')], [false, false], reason: 'whole, with the line to itself');
    await at(290);
    expect([cut('a-long-project-name'), cut(' › conveyor · homelab')], [true, false]);
    await at(203);
    expect(find.text('a-long-project-name'), findsNothing);
    expect([cut('conveyor'), cut(' · homelab')], [true, false]);
    // No gap after the ellipsis: the cut name is as wide as its glyphs (a whole number of them, in this mono font).
    final team = tester.renderObject<RenderParagraph>(find.descendant(of: find.text('conveyor'), matching: find.byType(RichText)));
    final glyphs = team.size.width / (team.getMaxIntrinsicWidth(double.infinity) / 'conveyor'.length);
    expect(glyphs, closeTo(glyphs.roundToDouble(), 0.05));
    await at(180);
    expect(tester.takeException(), isNull, reason: 'no overflow, well under a phone width');
    await at(900, team: null);
    expect(find.text(' · homelab'), findsOneWidget, reason: 'an agent outside a team: project · computer');
  });

  testWidgets('320 wide with the context bar: the project and team give way, the computer is never cut', (tester) async {
    Future<void> at(String computer, {String? team = 'conveyor'}) => tester.pumpWidget(MaterialApp(
        home: Material(
            child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                    width: 320,
                    child: AgentRow(name: 'lead', status: Status.working, age: '12m', context: 62, place: (project: 'a-long-project-name', team: team, computer: computer)))))));
    bool whole(Finder f) {
      final line = tester.renderObject<RenderParagraph>(find.descendant(of: f, matching: find.byType(RichText)));
      return line.size.width >= line.getMaxIntrinsicWidth(double.infinity) - 0.5;
    }
    // Longer and longer names, as far as the line itself holds them.
    for (final computer in ['homelab', 'mac-studio', 'mac-studio-m4', 'studio-mac-mini']) {
      for (final team in ['conveyor', null]) {
        await at(computer, team: team);
        expect(whole(find.textContaining(computer)), isTrue, reason: '$computer, team $team');
        expect(tester.takeException(), isNull);
      }
    }
  });
}
