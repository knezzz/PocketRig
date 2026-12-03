import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart' show fleet;
import 'package:pocket_rig/ui/dashboard_screen.dart';
import 'package:pocket_rig/ui/project_tally.dart' show hostActiveCounts;
import 'package:pocket_rig/ui/kit.dart' show AgentRow;
import 'package:pocket_rig/ui/rigs_home.dart' show RigsHome;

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

  testWidgets('every active agent on every host, needs you first; the rig and host on a wide window; the limits per host', (tester) async {
    await open(tester, 1280);
    expect(names(tester), ['lead', 'review', 'impl', 'attacker', 'impl'], reason: 'the two that need you, then the working ones; idle ones are not active');
    // Need you: the sidebar badge's number (the two agents and the daemon's action item), not a recount of the rows.
    expect(find.text('5 active on 2 hosts · 3 need you'), findsOneWidget);
    expect(hostActiveCounts(homelab).needs, 3);
    expect(tester.widget<AgentRow>(find.byType(AgentRow).first).extra, 'conveyor · homelab');
    expect(find.text('Claude 5h'), findsOneWidget, reason: 'from /api/provider/status');
    expect(find.text('71%'), findsOneWidget);
    expect(find.text('No usage reading'), findsOneWidget, reason: 'the offline host says so, no 0%');
    expect(find.text('macbook is offline: its agents are not listed'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the phone: no rig or host on the rows, the first 6, then + N more opening the Rigs home', (tester) async {
    var home = 0;
    // Four more working agents on conveyor: nine active.
    await open(tester, 390, onRigsHome: () => home++, before: () => archivedNodes['r-conveyor'] = [
      ...nodes['r-conveyor']!,
      for (final n in ['w1', 'w2', 'w3', 'w4'])
        {...nodes['r-adv']!.first, 'rigId': 'r-conveyor', 'rigName': 'conveyor', 'logicalId': n, 'nodeId': 'n-conveyor-$n', 'canonicalSessionName': '$n@conveyor'},
    ]);
    expect(find.text('9 active · 3 need you'), findsOneWidget);
    expect(names(tester), ['lead', 'review', 'impl', 'w1', 'w2', 'w3', '+ 3 more · Rigs home']);
    expect(tester.widget<AgentRow>(find.byType(AgentRow).first).extra, isNull);
    await tester.tap(find.text('+ 3 more · Rigs home'));
    expect(home, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a host that goes offline: its last lists are not shown or counted, its note says so', (tester) async {
    await open(tester, 1280);
    expect(names(tester), hasLength(5));
    homelabDown = true;
    await fleet.feedFor(homelab).refresh();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(fleet.feedFor(homelab).rigs, isNotEmpty, reason: 'the failed poll kept the last lists (the case)');
    expect(names(tester), isEmpty);
    expect(find.text('No active agents'), findsOneWidget);
    expect(find.text('0 active on 2 hosts'), findsOneWidget, reason: 'no agents and no need you from the offline host');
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
}
