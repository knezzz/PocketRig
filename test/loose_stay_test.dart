import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/main.dart' show AppScope;
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/ui/desktop_shell.dart' show AppShell;

import 'golden/fixtures.dart';

/// Agents outside a rig leave the feed only on a complete round that no longer finds them: a failed source proves nothing.
void main() {
  testWidgets('a failed source keeps its agents; one that answers without them takes them off', (tester) async {
    final store = await installFakes();
    showLoose = true;
    final feed = fleet.feedFor(homelab);
    Set<String> names() => {for (final a in feed.loose) a.name};
    Future<void> round() async {
      final done = feed.refresh(scan: true);
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await done;
    }

    await tester.pumpWidget(AppScope(store: store, child: MaterialApp(home: phone(store, const AppShell()))));
    await round();
    expect(names(), containsAll(['scratch', 'codex-fix']), reason: 'the daemon\'s tmux agents, Claude and Codex');
    final before = names();

    // SSH (hook file, tmux) fails on every round: the hook-only agent proves nothing by its absence and stays.
    SshExec.debugConnect = (h) async => throw Exception('ssh down');
    await round();
    expect(names(), before, reason: 'a failed or unreadable scan is not an exit');
    // The daemon still answers, now without the tmux agents: their panes are gone, however long SSH stays down.
    showLoose = false;
    await round();
    expect(names(), {'claude'}, reason: 'only the hook-only agent, whose source keeps failing, stays');

    // Both answer, and neither has them: their sessions ended.
    SshExec.debugConnect = (h) async => SshExec.fake(fakeShell);
    await round();
    expect(names(), isEmpty, reason: 'a complete round that does not find them');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a hook file read mid-write (empty or cut short) keeps the hook-only agents', (tester) async {
    final store = await installFakes();
    showLoose = true;
    final feed = fleet.feedFor(homelab);
    Set<String> names() => {for (final a in feed.loose) a.name};
    Future<void> round() async {
      final done = feed.refresh(scan: true);
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await done;
    }

    await tester.pumpWidget(AppScope(store: store, child: MaterialApp(home: phone(store, const AppShell()))));
    await round();
    expect(names(), contains('claude'), reason: 'sess-tab: known only from the hook file');
    for (final torn in ['torn', '[{"id": "sess-ta']) {
      SshExec.debugConnect = (h) async => SshExec.fake((cmd) async => cmd.contains('loose.json') ? torn : fakeShell(cmd));
      await round();
      expect(names(), contains('claude'), reason: 'read as "$torn": not an exit');
    }
    SshExec.debugConnect = (h) async => SshExec.fake((cmd) async => cmd.contains('loose.json') ? '[]' : fakeShell(cmd));
    await round();
    expect(names(), isNot(contains('claude')), reason: 'a whole file without it: its session ended');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
