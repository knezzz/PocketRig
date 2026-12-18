import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/agent_jobs.dart' show AgentJob;
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/data/subagents.dart';
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/ui/desktop_shell.dart' show AppShell;
import 'package:pocket_rig/ui/shells_screen.dart' show ShellsScreen;

import 'golden/fixtures.dart';

/// The hook feed of one loose agent: `scratch` in tmux, idle at its prompt.
String _hook() => jsonEncode([
      {
        'id': 'sess-scratch',
        'cwd': app,
        'tmux': 'scratch',
        'pane': '%7',
        'transcriptPath': '/Users/me/.claude/projects/-Users-me-code-app/sess-scratch.jsonl',
        'waiting': false,
        'activity': 'idle',
        'firstSeen': DateTime.now().subtract(const Duration(hours: 2)).millisecondsSinceEpoch,
        'activeAt': DateTime.now().subtract(const Duration(minutes: 1)).millisecondsSinceEpoch,
        'at': DateTime.now().millisecondsSinceEpoch,
      },
    ]);

void main() {
  testWidgets('a running subagent adds no row to the sidebar (rows hold still)', (tester) async {
    final store = await installFakes();
    showLoose = true;
    SshExec.debugConnect = (h) async => SshExec.fake((cmd) async => cmd.contains('loose.json') ? _hook() : await fakeShell(cmd));
    addTearDown(() => SshExec.debugConnect = null);
    tester.view.physicalSize = const Size(1280, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final feed = fleet.feedFor(homelab);
    await tester.pumpWidget(AppScope(store: store, child: MaterialApp(home: AppShell(key: UniqueKey()))));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Write the parser'), findsNothing, reason: 'nothing running yet');
    final scratchBefore = tester.getTopLeft(find.text('scratch')).dy, attackerBefore = tester.getTopLeft(find.text('attacker')).dy;

    // 'attacker' (working) is a seat of the conveyor rig, 'scratch' a loose agent: the feed keys running subagents by session.
    feed.subagents = {
      'sess-attacker': [Subagent(sessionId: 'sess-attacker', agentId: 'a1', description: 'Write the parser', type: 'general-purpose')],
      'sess-scratch': [Subagent(sessionId: 'sess-scratch', agentId: 'a2', type: 'Explore')],
      'sess-nobody': [Subagent(sessionId: 'sess-nobody', agentId: 'a3', description: 'Belongs to no agent here')],
    };
    await feed.refresh();
    await tester.pump(const Duration(milliseconds: 400));

    // The sidebar lists agents only: what one runs is a muted count on its own row, so nothing below it moves.
    expect(find.text('Write the parser'), findsNothing);
    expect(find.text('Explore'), findsNothing);
    expect(find.byTooltip('1 subagent'), findsNWidgets(2), reason: 'attacker and scratch each run one; the third belongs to no agent here');
    expect(tester.getTopLeft(find.text('scratch')).dy, scratchBefore, reason: 'no row came in: the rows below did not move');
    expect(tester.getTopLeft(find.text('attacker')).dy, attackerBefore);
    // Shells count too, on the same row.
    final attacker = [for (final r in feed.rigs) ...r.seats].firstWhere((s) => s.logicalId == 'attacker');
    attacker.jobs = AgentJob.parse("J\t1\tS\t01:00\t0\t0\t/bin/zsh -c eval 'one' < /dev/null\nJ\t2\tS\t02:00\t0\t0\t/bin/zsh -c eval 'two' < /dev/null\n");
    // ignore: invalid_use_of_protected_member
    feed.notifyListeners();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byTooltip('2 shells · 1 subagent'), findsOneWidget);
    expect(tester.getTopLeft(find.text('scratch')).dy, scratchBefore, reason: 'still no movement');
    // A tap on the count opens the agent's shells.
    expect(find.bySemanticsLabel(RegExp(r'runs 2 shells, 1 subagent$')), findsOneWidget, reason: 'a screen reader says it with commas');
    await tester.tap(find.byTooltip('2 shells · 1 subagent'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(ShellsScreen), findsOneWidget);
  });
}
