import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/data/rig_git.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/ui/rig/rig_bar.dart' show RigBar;
import 'package:pocket_rig/ui/rig/rig_subline.dart';
import 'package:pocket_rig/ui/pr_colors.dart' show CheckKind, checkColor;
import 'package:pocket_rig/ui/theme.dart';

import 'golden/fixtures.dart';

void main() {
  Future<void> open(WidgetTester tester, {String? git}) async {
    final store = await installFakes();
    RigGit.reset();
    addTearDown(RigGit.reset);
    if (git != null) {
      SshExec.debugConnect = (h) async => SshExec.fake((cmd) async => cmd.contains('pocketrig-status') ? git : fakeShell(cmd));
    }
    final r = rigsWithSeatsFromFixture().firstWhere((r) => r.rig.id == 'r-conveyor');
    await tester.pumpWidget(MaterialApp(home: phone(store, Scaffold(body: RigSubLine(rig: r.rig, seats: r.seats, projectName: 'app')))));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('the line has no agent count, however many agents are up', (tester) async {
    final store = await installFakes();
    RigGit.reset();
    addTearDown(RigGit.reset);
    final r = rigsWithSeatsFromFixture().firstWhere((r) => r.rig.id == 'r-adv');
    await tester.pumpWidget(MaterialApp(home: phone(store, Scaffold(body: RigSubLine(rig: r.rig, seats: r.seats, projectName: 'app')))));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining(RegExp(r'^\d+ agents?$')), findsNothing);
  });

  testWidgets('a PR with a failing check: branch, ↑, changed, PR #n state ↗, checks in the Primer failed colour', (tester) async {
    await open(tester, git: gitOutput.replaceFirst('"status":"IN_PROGRESS","conclusion":""', '"status":"COMPLETED","conclusion":"FAILURE"'));
    expect(find.text('feat/409-retry'), findsOneWidget);
    expect(find.text('↑2'), findsOneWidget);
    expect(find.text('3 changed'), findsOneWidget);
    expect(find.text('PR #42'), findsOneWidget);
    expect(find.text('open'), findsOneWidget);
    expect(tester.widget<Text>(find.text('checks 2/3')).style!.color, checkColor(Tokens.light, CheckKind.failed));
    expect(find.textContaining('agents'), findsNothing, reason: 'no count');
    expect(find.byIcon(Icons.north_east), findsOneWidget, reason: '↗ says the PR opens in the browser');
  });

  testWidgets('no PR, and gh missing: the branch and its changes, no PR words, no error', (tester) async {
    // gh missing prints nothing after the PR marker, the same as a branch with no PR.
    await open(tester, git: gitOutput.substring(0, gitOutput.indexOf('@@pocketrig-pr') + '@@pocketrig-pr\n'.length));
    expect(find.text('feat/409-retry'), findsOneWidget);
    expect(find.text('3 changed'), findsOneWidget);
    expect(find.textContaining('PR #'), findsNothing);
    expect(find.textContaining('checks'), findsNothing);
    expect(find.textContaining('gh'), findsNothing);
  });

  testWidgets('narrow windows: the line shortens (ellipsis) and never overflows, on a phone width too', (tester) async {
    final long = gitOutput.replaceAll('feat/409-retry', 'feature/409-retry-the-sync-after-reconnect-with-a-long-name');
    for (final width in [560.0, 400.0, 330.0, 290.0, 240.0, 200.0]) {
      await tester.binding.setSurfaceSize(Size(width, 700));
      await open(tester, git: long.replaceFirst('"status":"IN_PROGRESS","conclusion":""', '"status":"COMPLETED","conclusion":"FAILURE"'));
      expect(tester.takeException(), isNull, reason: 'no overflow at $width wide');
      expect(find.text('PR #42'), findsOneWidget, reason: 'the PR stays whole at $width');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    }
    addTearDown(() => tester.binding.setSurfaceSize(null));
  });

  testWidgets('a draft PR says draft in the muted colour', (tester) async {
    await open(tester, git: gitOutput.replaceFirst('"state":"OPEN"', '"state":"OPEN","isDraft":true'));
    expect(find.text('draft'), findsOneWidget);
    expect(find.text('open'), findsNothing);
  });

  testWidgets('not a repo: the worktree chip stays, as before', (tester) async {
    await open(tester, git: '');
    expect(find.text('feat/409-retry'), findsNothing);
    expect(find.text('main'), findsOneWidget);
  });

  testWidgets('one reading per rig: two lines on the same folder ask once, and not again before 60 s', (tester) async {
    var reads = 0;
    final store = await installFakes();
    RigGit.reset();
    addTearDown(RigGit.reset);
    SshExec.debugConnect = (h) async => SshExec.fake((cmd) async {
          if (cmd.contains('pocketrig-status')) reads++;
          return cmd.contains('pocketrig-status') ? gitOutput : fakeShell(cmd);
        });
    final r = rigsWithSeatsFromFixture().firstWhere((r) => r.rig.id == 'r-conveyor');
    final line = RigSubLine(rig: r.rig, seats: r.seats, projectName: 'app');
    await tester.pumpWidget(MaterialApp(home: phone(store, Scaffold(body: Column(children: [line, RigSubLine(rig: r.rig, seats: r.seats, projectName: 'app')])))));
    await tester.pump(const Duration(seconds: 30));
    expect(reads, 1, reason: 'one git and gh read for the rig, however many views show it');
    await tester.pump(const Duration(seconds: 31));
    expect(reads, 2, reason: 'then every 60 s');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 120));
    expect(reads, 2, reason: 'and nothing once no view shows it');
  });

  bool cut(WidgetTester tester, String text) => tester.renderObject<RenderParagraph>(find.text(text)).didExceedMaxLines;

  testWidgets('the Mac rig bar at 380, 440 and 560: the title and PR #N whole, the branch chip never empty, no overflow',
      (tester) async {
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    final failing = gitOutput.replaceFirst('"status":"IN_PROGRESS","conclusion":""', '"status":"COMPLETED","conclusion":"FAILURE"');
    SshExec.debugConnect = (h) async => SshExec.fake((cmd) async => cmd.contains('pocketrig-status') ? failing : fakeShell(cmd));
    addTearDown(() => SshExec.debugConnect = null);
    for (final width in [380.0, 440.0, 560.0]) {
      tester.view
        ..physicalSize = Size(width, 700)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = await installFakes();
      RigGit.reset();
      final r = rigsWithSeatsFromFixture().firstWhere((r) => r.rig.id == 'r-conveyor');
      await tester.pumpWidget(MaterialApp(
          home: phone(store, Scaffold(body: RigBar(rig: r.rig, seats: r.seats, projectName: 'app')), width: width)));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull, reason: 'no overflow at $width');
      final title = find.textContaining('conveyor').first;
      expect(tester.renderObject<RenderParagraph>(title).didExceedMaxLines, isFalse, reason: 'the title is whole at $width');
      expect(cut(tester, 'PR #42'), isFalse, reason: 'PR #N is whole at $width');
      expect(tester.getSize(find.text('feat/409-retry')).width, greaterThan(40), reason: 'the chip keeps ~6 characters at $width');
      expect(find.text('New'), width < 520 ? findsNothing : findsOneWidget, reason: 'under 520 the bar\'s buttons are icons alone');
      expect(find.byTooltip('Team details'), width < 520 ? findsOneWidget : findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    }
    RigGit.reset();
  });

  testWidgets('a narrow line gives way in order: the chip to ~6 characters, then N changed, the PR state and checks words, then ↑↓',
      (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final long = gitOutput
        .replaceAll('feat/409-retry', 'feature/409-retry-the-sync-after-reconnect')
        .replaceFirst('"status":"IN_PROGRESS","conclusion":""', '"status":"COMPLETED","conclusion":"FAILURE"');
    final seen = <double, Set<String>>{};
    for (final width in [560.0, 240.0, 180.0, 150.0, 110.0]) {
      await tester.binding.setSurfaceSize(Size(width, 700));
      await open(tester, git: long);
      expect(tester.takeException(), isNull, reason: 'no overflow at $width');
      expect(cut(tester, 'PR #42'), isFalse, reason: 'PR #N whole at $width');
      final chip = find.text('feature/409-retry-the-sync-after-reconnect');
      expect(tester.getSize(chip).width, greaterThan(40), reason: 'the chip never empty at $width');
      seen[width] = {
        for (final t in ['↑2', '3 changed', 'open', 'checks 2/3'])
          if (find.text(t).evaluate().isNotEmpty) t
      };
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    }
    expect(seen[560], {'↑2', '3 changed', 'open', 'checks 2/3'}, reason: 'all of it with room');
    // Each narrower width shows a subset of the wider one, and ↑↓ is the last of them to go.
    expect(seen[240]!.difference(seen[560]!), isEmpty);
    expect(seen[180]!.difference(seen[240]!), isEmpty);
    expect(seen[150]!.difference(seen[180]!), isEmpty);
    expect(seen[110]!.difference(seen[150]!), isEmpty);
    for (final w in [240.0, 180.0, 150.0, 110.0]) {
      if (seen[w]!.isNotEmpty) expect(seen[w], contains('↑2'), reason: '↑↓ goes last ($w: ${seen[w]})');
      if (seen[w]!.contains('3 changed')) expect(seen[w], containsAll(['↑2']), reason: 'N changed goes before ↑↓');
      if (seen[w]!.contains('open')) expect(seen[w], contains('checks 2/3'), reason: 'the state word goes before the checks words');
    }
    expect(seen[110], isNot(contains('3 changed')), reason: 'a narrow line drops N changed: ${seen[110]}');
  });
}
