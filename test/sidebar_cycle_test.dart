import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/models.dart';

import 'desktop_test.dart' show pumpDesktop;
import 'golden/fixtures.dart';

/// The sidebar chevron (a team's three-bar button) cycles collapsed > active only > all > collapsed, turning 0, 0.125, 0.25 (a team's: right when folded, down when open).
void main() {
  testWidgets('three taps on a project chevron and on a rig chevron cycle the three views, the arrow at 0, 0.125 and 0.25 turns', (tester) async {
    final store = await installFakes();
    await pumpDesktop(tester, store);
    for (var i = 0; i < 5 && find.text('app').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final sidebar = find.descendant(of: find.byKey(const ValueKey('sidebar')), matching: find.byType(ListView)).first;
    double turns(String tip) => tester.widget<AnimatedRotation>(
        find.descendant(of: find.descendant(of: sidebar, matching: find.byTooltip(tip)), matching: find.byType(AnimatedRotation))).turns;

    Future<void> cycle(String name, List<String> tips, List<double>? rot) async {
      for (var i = 0; i < 3; i++) {
        final tip = tips[i];
        expect(find.descendant(of: sidebar, matching: find.byTooltip(tip)), findsOneWidget, reason: '$name step $i: $tip');
        if (rot != null) expect(turns(tip), rot[i], reason: '$name step $i');
        await tester.tap(find.descendant(of: sidebar, matching: find.byTooltip(tip)));
        await tester.pump();
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300)); // an open waits two frames, then runs 200 ms
      }
    }

    // A project starts showing all: collapsed, then active, then all again.
    fleet.setView(Fleet.folderKey(homelab, '/Users/me/code/app'), RigView.collapsed);
    await tester.pump();
    await cycle('project', ['app collapsed', 'app showing active agents', 'app showing all agents'], [0, 0.125, 0.25]);
    expect(find.descendant(of: sidebar, matching: find.byTooltip('app collapsed')), findsOneWidget, reason: 'back to collapsed');
    fleet.setView(Fleet.folderKey(homelab, '/Users/me/code/app'), RigView.all);
    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300)); // the rows open again: two frames, then 200 ms

    // The conveyor rig has active agents, so it cycles active, all, collapsed, active.
    // A team's button is three bars, not a chevron: no turns to check.
    await cycle('rig', ['conveyor showing working and watched agents', 'conveyor showing all agents', 'conveyor showing the main agent only'], null);
    expect(find.descendant(of: sidebar, matching: find.byTooltip('conveyor showing working and watched agents')), findsOneWidget, reason: 'and round again');
  });

  testWidgets('a rig with nothing running cycles collapsed, active only (one muted line, No active agents), all, collapsed; an idle agent still runs: it keeps its row', (tester) async {
    final store = await installFakes();
    await pumpDesktop(tester, store);
    final feed = fleet.feedFor(homelab);
    Seat seat(String id, {bool stopped = false}) =>
        Seat(rigId: 'ri', logicalId: id, cwd: '/w/idleproj', runtime: 'claude-code', sessionName: '$id@quiet', activity: 'idle', intentionallyStopped: stopped);
    feed.rigs = [
      RigWithSeats(Rig(id: 'ri', name: 'quiet', nodeCount: 2, runningCount: 1, attentionCount: 0, status: 'running'), [seat('dozing'), seat('off', stopped: true)]),
    ];
    // ignore: invalid_use_of_protected_member
    feed.notifyListeners();
    await tester.pump(const Duration(milliseconds: 300));
    final sidebar = find.descendant(of: find.byKey(const ValueKey('sidebar')), matching: find.byType(ListView)).first;
    Finder tip(String t) => find.descendant(of: sidebar, matching: find.byTooltip(t));
    expect(tip('quiet showing working and watched agents'), findsOneWidget, reason: 'an idle agent runs: the rig starts on active, not folded');
    expect(find.text('dozing'), findsNothing, reason: 'working and watched: an idle agent is only in all');
    expect(find.text('off'), findsNothing, reason: 'a stopped one is not in the active view');
    // Stop the idle one too: nothing runs, the view says so.
    feed.rigs = [RigWithSeats(feed.rigs.single.rig, [seat('dozing', stopped: true), seat('off', stopped: true)])];
    // ignore: invalid_use_of_protected_member
    feed.notifyListeners();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tip('quiet showing the main agent only'), findsOneWidget, reason: 'nothing runs: it starts folded');
  });

  testWidgets('a project with nothing running cycles the same way: collapsed, active only with the line, all', (tester) async {
    final store = await installFakes();
    await pumpDesktop(tester, store);
    final feed = fleet.feedFor(homelab);
    feed.rigs = [
      RigWithSeats(Rig(id: 'ri', name: 'idlerig', nodeCount: 1, runningCount: 1, attentionCount: 0, status: 'running'),
          [Seat(rigId: 'ri', logicalId: 'a', cwd: '/w/idleproj', runtime: 'claude-code', sessionName: 'a@idlerig', intentionallyStopped: true)]),
    ];
    // ignore: invalid_use_of_protected_member
    feed.notifyListeners();
    await tester.pump(const Duration(milliseconds: 300));
    final sidebar = find.descendant(of: find.byKey(const ValueKey('sidebar')), matching: find.byType(ListView)).first;
    Finder tip(String t) => find.descendant(of: sidebar, matching: find.byTooltip(t));
    Future<void> tap(String t) async {
      await tester.ensureVisible(tip(t));
      await tester.pump();
      await tester.tap(tip(t));
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(find.text('idlerig'), findsWidgets, reason: 'a project that starts on all');
    await tap('idleproj showing all agents');
    expect(tip('idleproj collapsed'), findsOneWidget);
    await tap('idleproj collapsed');
    expect(tester.widget<AnimatedRotation>(find.descendant(of: tip('idleproj showing active agents'), matching: find.byType(AnimatedRotation))).turns, 0.125);
    expect(find.descendant(of: sidebar, matching: find.text('No active agents')), findsOneWidget);
    expect(tester.getTopLeft(find.text('No active agents')).dx - tester.getRect(sidebar).left, 53 + 22, reason: 'under a project: where its rigs\' names start');
    await tap('idleproj showing active agents');
    expect(tip('idleproj showing all agents'), findsOneWidget);
    expect(find.descendant(of: sidebar, matching: find.text('No active agents')), findsNothing);
  });
}
