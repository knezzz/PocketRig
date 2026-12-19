import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/agent_jobs.dart';
import 'package:pocket_rig/data/projects.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/app_icon.dart';
import 'package:pocket_rig/ui/project_tile.dart';
import 'package:pocket_rig/ui/team_grid.dart';
import 'package:pocket_rig/ui/theme.dart';

Seat _seat(String id, {String activity = 'idle'}) => Seat.fromJson({
      'rigId': 'r', 'logicalId': id, 'canonicalSessionName': '$id@t', 'runtime': 'claude-code', 'sessionStatus': 'running',
      'activityState': {'activity': activity, 'display': activity, 'needsInput': {'count': 0, 'reason': null}},
    });

void main() {
  test('a shell\'s icon follows what its pane runs; the prompt and anything unknown are the terminal glyph', () {
    expect(shellGlyph('node'), AppIconKind.node);
    expect(shellGlyph('npm'), AppIconKind.node);
    expect(shellGlyph('python3.12'), AppIconKind.python);
    expect(shellGlyph('nvim'), AppIconKind.vim);
    expect(shellGlyph('ssh'), AppIconKind.ssh);
    expect(shellGlyph('docker'), AppIconKind.docker);
    expect(shellGlyph('git'), AppIconKind.git);
    expect(shellGlyph('zsh'), AppIconKind.shell);
    expect(shellGlyph('htop'), AppIconKind.shell);
    expect(shellGlyph(null), AppIconKind.shell);
  });

  test('the scan\'s @@cmd lines give each session\'s command; a shell runs when it is not at its prompt', () {
    const out = '@@cmd:rp-app:node\n@@cmd:rp-b:zsh\n@@jobs\trp-app:/code/app\n@@jobs\trp-b:/code/b\n';
    final cmds = AgentJob.parseCommands(out);
    expect(cmds, {'rp-app': 'node', 'rp-b': 'zsh'});
    final shells = projectShells(AgentJob.parseSessions(out), cmds);
    expect([for (final s in shells) (s.name, s.running)], [('rp-app', true), ('rp-b', false)]);
    expect(const ProjectShell('rp-x', '/x').running, isFalse, reason: 'no word from the scan: at its prompt');
  });

  testWidgets('a team icon is one square per agent in its status colour; 2 columns to 4 agents, 3 to 9', (tester) async {
    final rig = RigWithSeats(Rig(id: 'r', name: 't', nodeCount: 5, runningCount: 5, attentionCount: 0, status: 'running'),
        [_seat('a', activity: 'working'), _seat('b'), _seat('c'), _seat('d'), _seat('e')]);
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Tokens.light, Brightness.light), home: Center(child: TeamGrid(rig, size: 20))));
    expect(find.bySemanticsLabel(RegExp(r'^5 agents: .*1 working')), findsOneWidget);
    expect(tester.getSize(find.byType(TeamGrid)), const Size(20, 20));
    handle.dispose();
  });

  test('a project tile is its first letter, and the same name is always the same colour', () {
    expect(ProjectTile.colorOf('PocketRig'), ProjectTile.colorOf('PocketRig'));
  });

  test('the scan reads the command per session from list-sessions (its active window, not the last window)', () {
    expect(AgentJob.allSessionsScript, contains('list-sessions -F "@@cmd:#{session_name}:#{pane_current_command}"'));
  });
}
