import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/agent_jobs.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/ui/shells_screen.dart';

import 'golden/fixtures.dart';

void main() {
  testWidgets('the shells page: breadcrumb under the title, the tapped shell first with its command and age, and never "finished" for a '
      'shell the scan saw running', (tester) async {
    final store = await installFakes();
    SshExec.debugConnect = (h) async => SshExec.fake(fakeShell); // answers no shell list: the live poll is empty
    addTearDown(() => SshExec.debugConnect = null);
    await fleet.feedFor(homelab).refresh();
    final seat = fleet.feedFor(homelab).rigs.firstWhere((r) => r.rig.name == 'conveyor').seats.firstWhere((s) => s.logicalId == 'impl');
    final job = AgentJob.parse(
        'J\t4201\tS\t00:41:00\t0\t0\t/bin/zsh -c source /h/.claude/shell-snapshots/s.sh && eval \'dev server\' < /dev/null && pwd -P >| /tmp/x\n').single;
    await tester.pumpWidget(MaterialApp(
        home: phone(store, ShellsScreen(host: homelab, seat: seat, title: 'impl', project: 'app', rigName: 'conveyor', tapped: job))));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text('impl · shells'), findsOneWidget);
    expect(find.textContaining('app › conveyor', findRichText: true), findsOneWidget, reason: 'host · project › rig under the title');
    expect(find.text('dev server'), findsOneWidget, reason: 'the shell the row showed');
    expect(find.text('up 41m'), findsOneWidget);
    expect(find.textContaining('finished'), findsNothing, reason: 'the scan saw it running');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
