import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/plugins.dart';
import 'package:pocket_rig/main.dart' show AppScope;
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/ui/hosts/host_editor.dart';
import 'package:pocket_rig/models.dart' show Seat;
import 'package:pocket_rig/ui/plugin_tab.dart' show projectPathOfRig, rigPluginEnv;
import 'package:pocket_rig/ui/project_screen.dart';
import 'package:pocket_rig/ui/rig_screen.dart';
import 'package:pocket_rig/ui/theme.dart' show animateStatusSpinners;

import 'golden/fixtures.dart';

/// A plugin "health" whose tab shows on the rig, project and host screens, and one "agentonly" that does not.
final _listing = '@@/p/health\n${jsonEncode({
      'id': 'health',
      'name': 'Health',
      'tabs': [
        {'id': 'main', 'title': 'Vitals', 'on': ['rig', 'project', 'host'], 'render': 'markdown', 'run': 'vitals'},
      ],
    })}\n@@/p/agentonly\n${jsonEncode({
      'id': 'agentonly',
      'name': 'Agent only',
      'tabs': [
        {'id': 'x', 'title': 'Hidden here', 'on': ['agent'], 'render': 'markdown', 'run': 'x'},
      ],
    })}\n';

String _framed(String out) => '0\n${base64.encode(utf8.encode(''))}\n$out';

void main() {
  late List<String> ran;
  setUp(() {
    animateStatusSpinners = false;
    ran = [];
    pluginStore.clear();
  });
  /// After installFakes, which sets its own fake host.
  void fakeHost({bool plugins = true}) => SshExec.debugConnect = (h) async => SshExec.fake((c) async {
        if (c.contains('plugin.json')) return plugins ? _listing : '';
        if (c.contains('vitals')) {
          ran.add(c);
          return _framed('**all systems go**');
        }
        return fakeShell(c);
      });

  tearDown(() {
    SshExec.debugConnect = null;
    pluginStore.clear();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  testWidgets('a rig page gets the plugin\'s tab after its own, and runs it with the rig in its environment', (tester) async {
    final store = await installFakes();
    fakeHost();
    await tester.pumpWidget(MaterialApp(home: phone(store, RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app'))));
    await settle(tester);
    expect(find.text('Vitals'), findsOneWidget);
    expect(find.text('Hidden here'), findsNothing, reason: 'an agent tab is not a rig tab');
    expect(tester.getTopLeft(find.text('Vitals')).dx, greaterThan(tester.getTopLeft(find.text('Work')).dx));
    expect(ran, isEmpty, reason: 'nothing runs until the tab is opened');

    await tester.tap(find.text('Vitals'));
    await settle(tester);
    expect(find.text('all systems go'), findsOneWidget);
    expect(ran.single, contains('PR_RIG='));
    expect(ran.single, contains('conveyor'));

    await tester.tap(find.text('Agents'));
    await settle(tester);
    expect(find.text('all systems go'), findsNothing, reason: 'back to the rig\'s own tab');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a rig tab is told the first agent\'s cwd too: a worktree rig\'s branch lives there, PR_PROJECT is unchanged', (tester) async {
    final store = await installFakes();
    final host = store.active!;
    final rig = rigFromFixture('r-conveyor');
    final seats = [
      Seat(rigId: rig.id, logicalId: 'a', cwd: '/w/app/.claude/worktrees/x'),
      Seat(rigId: rig.id, logicalId: 'b', cwd: '/w/app'),
    ];
    final env = rigPluginEnv(host, rig, seats);
    expect(env['PR_CWD'], '/w/app/.claude/worktrees/x');
    expect(env['PR_PROJECT'], projectPathOfRig(host, rig.id) ?? '/w/app/.claude/worktrees/x');
    expect(rigPluginEnv(host, rig, [])['PR_CWD'], '');
  });

  testWidgets('a project page gets it too: the strip scrolls, the tab runs with the project folder', (tester) async {
    final store = await installFakes();
    fakeHost();
    await tester.pumpWidget(MaterialApp(home: phone(store, const ProjectScreen(path: app))));
    await settle(tester);
    expect(find.text('Vitals'), findsOneWidget);
    await tester.tap(find.text('Vitals'));
    await settle(tester);
    expect(find.text('all systems go'), findsOneWidget);
    expect(ran.single, contains('PR_PROJECT='));
    expect(ran.single, contains(app));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a host without plugins has no extra tabs: the project page keeps its Segmented', (tester) async {
    final store = await installFakes();
    fakeHost(plugins: false);
    await tester.pumpWidget(MaterialApp(home: phone(store, const ProjectScreen(path: app))));
    await settle(tester);
    expect(find.text('Vitals'), findsNothing);
    expect(find.text('Overview'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the host editor lists the host\'s plugin tabs; a row opens its page and runs it', (tester) async {
    final store = await installFakes();
    fakeHost();
    HostEditor.checkOnOpen = false;
    addTearDown(() => HostEditor.checkOnOpen = true);
    await tester.pumpWidget(AppScope(store: store, child: MaterialApp(home: HostEditor(host: homelab))));
    await settle(tester);
    await tester.scrollUntilVisible(find.text('Vitals'), 200, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text('Vitals')); // found is not on screen: the list builds past its edge
    await tester.pump();
    expect(find.text('Health'), findsAtLeastNWidgets(1), reason: 'the plugin under its tab (the editor has its own Health section too: it all builds now)');
    await tester.tap(find.text('Vitals'));
    await settle(tester);
    expect(find.text('all systems go'), findsOneWidget);
    expect(ran.single, contains('PR_HOST='));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
