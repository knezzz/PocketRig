import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/git_status.dart';
import 'package:pocket_rig/data/projects.dart';
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/ui/tab_strip.dart';
import 'package:pocket_rig/ui/project_screen.dart';
import 'package:pocket_rig/ui/project/worktree_delete.dart';

import 'golden/fixtures.dart';

void main() {
  group('with a real repo', () {
    late Directory tmp;
    late String repo;
    final ssh = SshExec.fake((cmd) async {
      final r = await Process.run('/bin/sh', ['-c', cmd]);
      return '${r.stdout}${r.stderr}';
    });
    Future<String> sh(String dir, String args) async {
      final r = await Process.run('/bin/sh', ['-c', 'cd ${shQuote(dir)} && $args']);
      if (r.exitCode != 0) fail('$args: ${r.stderr}');
      return r.stdout as String;
    }

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('pr-wt-del');
      repo = '${tmp.resolveSymbolicLinksSync()}/app';
      await sh(tmp.path, 'git init -q -b main app');
      await sh(repo, 'git -c user.email=t@t -c user.name=t commit -q --allow-empty -m one');
    });
    tearDown(() => tmp.delete(recursive: true));

    test('a clean worktree is removed, its branch stays', () async {
      final path = await ssh.addWorktree(repo, 'feat/clean');
      expect(await ssh.worktreeChanges(path), isEmpty);
      await ssh.removeWorktree(repo, path);
      expect(Directory(path).existsSync(), isFalse);
      expect(await sh(repo, 'git branch --list feat/clean'), contains('feat/clean'), reason: 'the branch is kept');
    });

    test('a dirty one is listed, refused without force, and removed with it; the branch stays', () async {
      final path = await ssh.addWorktree(repo, 'feat/dirty');
      File('$path/new.txt').writeAsStringSync('x');
      File('$path/README').writeAsStringSync('y');
      await sh(path, 'git add README && git -c user.email=t@t -c user.name=t commit -q -m r && echo z >> README');
      expect(await ssh.worktreeChanges(path), unorderedEquals(['new.txt', 'README']));
      await expectLater(ssh.removeWorktree(repo, path), throwsA(anything));
      expect(Directory(path).existsSync(), isTrue, reason: 'git refused: nothing was lost');
      await ssh.removeWorktree(repo, path, force: true);
      expect(Directory(path).existsSync(), isFalse);
      expect(await sh(repo, 'git branch --list feat/dirty'), contains('feat/dirty'));
    });

    test('the Delete dialog and the Changes section name the same files: an edited, a staged and an untracked one', () async {
      final path = await ssh.addWorktree(repo, 'feat/same');
      const c = '-c user.email=t@t -c user.name=t';
      File('$path/edited.txt').writeAsStringSync('one\n');
      File('$path/other.txt').writeAsStringSync('one\n');
      await sh(path, 'git add edited.txt other.txt && git $c commit -q -m files');
      File('$path/edited.txt').writeAsStringSync('one\ntwo\n'); // edited, not staged
      File('$path/other.txt').writeAsStringSync('one\nthree\n');
      await sh(path, 'git add other.txt'); // staged
      File('$path/fresh.txt').writeAsStringSync('new\n'); // untracked
      final delete = (await ssh.worktreeChanges(path)).toSet();
      final changes = (await ssh.gitStatus(path)).changeRows.map((r) => r.$2).toSet();
      expect(delete, {'edited.txt', 'other.txt', 'fresh.txt'});
      expect(changes, delete, reason: 'the page lists the files the dialog says will be lost');
    });

    /// `git worktree remove` fails partway: a folder in it can't be emptied while git runs ([stays]: nor afterwards).
    SshExec halfway(String path, {bool stays = false}) => SshExec.fake((cmd) async {
          final remove = cmd.contains('worktree remove');
          if (remove) await sh(path, 'chmod a-w locked');
          final r = await Process.run('/bin/sh', ['-c', cmd]);
          if (remove && !stays) await sh(path, 'chmod u+w locked');
          return '${r.stdout}${r.stderr}';
        });
    Future<String> withLocked(String branch) async {
      await sh(repo, 'echo locked/ >> .git/info/exclude');
      final path = await ssh.addWorktree(repo, branch);
      Directory('$path/locked').createSync();
      File('$path/locked/f').writeAsStringSync('x');
      return path;
    }

    test('git forgets a worktree whose folder it could not finish deleting: the rest is deleted too', () async {
      final path = await withLocked('feat/half');
      await halfway(path).removeWorktree(repo, path);
      expect(Directory(path).existsSync(), isFalse);
      expect((await ssh.worktrees(repo)).length, 1);
    });

    test('what can\'t be deleted at all is said, not reported as done', () async {
      final path = await withLocked('feat/stuck');
      await expectLater(halfway(path, stays: true).removeWorktree(repo, path),
          throwsA(predicate((e) => '$e'.contains('Permission denied'))));
      await sh(path, 'chmod u+w locked');
    });

    test('the rm after a failed delete refuses what git still lists, a repository, the project or above, and a failed list',
        () async {
      final root = tmp.resolveSymbolicLinksSync();
      final listed = await ssh.addWorktree(repo, 'feat/listed');
      final clone = '$root/clone';
      await sh(root, 'git init -q clone');
      final stray = '$root/stray';
      Directory(stray).createSync();
      // git "fails to delete" without running, so only the guard decides what happens to the folder.
      SshExec after({bool listFails = false}) => SshExec.fake((cmd) async {
            if (cmd.contains('worktree remove')) return "error: failed to delete 'x': Directory not empty";
            final r = await Process.run('/bin/sh', ['-c', listFails ? cmd.replaceAll('git worktree list', 'false') : cmd]);
            return '${r.stdout}${r.stderr}';
          });
      for (final path in [listed, clone, repo, root]) {
        await expectLater(after().removeWorktree(repo, path), throwsA(anything), reason: path);
        expect(Directory(path).existsSync(), isTrue, reason: path);
      }
      await expectLater(after(listFails: true).removeWorktree(repo, stray), throwsA(anything));
      expect(Directory(stray).existsSync(), isTrue, reason: 'no list, no delete');
      await after().removeWorktree(repo, stray);
      expect(Directory(stray).existsSync(), isFalse, reason: 'the same folder goes once git can say it is not listed');
    });

    test('a listed folder that lost its .git is relinked, so git lists its changes and removes it as usual', () async {
      final path = await ssh.addWorktree(repo, 'feat/relink');
      File('$path/new.txt').writeAsStringSync('x');
      File('$path/.git').deleteSync();
      await expectLater(ssh.removeWorktree(repo, path, force: true), throwsA(anything));
      expect(File('$path/new.txt').existsSync(), isTrue, reason: 'git refused: nothing was lost');
      await ssh.repairWorktree(repo, path);
      expect(await ssh.worktreeChanges(path), ['new.txt']);
      await ssh.removeWorktree(repo, path, force: true);
      expect(Directory(path).existsSync(), isFalse);
    });

    test('a moved repository\'s worktree is relinked: its uncommitted file is listed and an unforced remove keeps it', () async {
      final root = tmp.resolveSymbolicLinksSync();
      final path = '$root/wt';
      await sh(repo, 'git worktree add -q -b out ${shQuote(path)}');
      File('$path/mine.txt').writeAsStringSync('x');
      await sh(root, 'mv app moved');
      await ssh.repairWorktree('$root/moved', path);
      expect(await ssh.worktreeChanges(path), ['mine.txt']);
      await expectLater(ssh.removeWorktree('$root/moved', path), throwsA(anything));
      expect(File('$path/mine.txt').existsSync(), isTrue);
    });

    test('a listed folder without its .git is not "missing": it keeps Delete, and shows no one else\'s changes', () async {
      final path = await ssh.addWorktree(repo, 'feat/nogit2');
      File('$path/.git').deleteSync();
      File('$repo/mine.txt').writeAsStringSync('main checkout work');
      final w = (await ssh.worktrees(repo)).last;
      expect((w.missing, w.changed), (false, 0));
    });

    test('the path is one quoted argument: spaces, quotes, a dollar and a backtick survive', () async {
      for (final (i, name) in ['my wt', "it's", r'a"b$HOME`x`;y'].indexed) {
        final path = '${tmp.resolveSymbolicLinksSync()}/$name';
        await sh(repo, 'git worktree add -q -b b$i ${shQuote(path)}');
        expect(Directory(path).existsSync(), isTrue, reason: name);
        await ssh.removeWorktree(repo, path);
        expect(Directory(path).existsSync(), isFalse, reason: name);
      }
      expect((await ssh.worktrees(repo)).length, 1);
    });
  });

  test('the dialog text: clean is plain; dirty lists a few and says Delete anyway; what runs there is named; the branch is kept', () {
    final clean = deleteWorktreeText(name: 'fix', branch: 'fix/x', shownPath: '~/app/.claude/worktrees/fix', changes: const []);
    expect(clean.dirty, isFalse);
    expect(clean.action, 'Delete');
    expect(clean.body, contains('The branch fix/x is kept.'));
    expect(clean.body, contains('Ignored files in it (like .env or build output) are deleted too.'));
    expect(clean.body, isNot(contains('will be lost')));

    final dirty = deleteWorktreeText(
        name: 'fix',
        branch: 'fix/x',
        shownPath: '~/w',
        changes: ['a', 'b', 'c', 'd', 'e', 'f', 'g'],
        agents: ['lead'],
        shells: ['rp-fix']);
    expect(dirty.dirty, isTrue);
    expect(dirty.action, 'Delete anyway');
    expect(dirty.body, contains('7 changed files will be lost: a, b, c, d, e and 2 more.'));
    expect(dirty.body, contains('lead (agent), rp-fix (shell)'));
    expect(dirty.body, contains('not stopped'));
    expect(dirty.body, contains('Ignored files in it'));
    expect(deleteWorktreeText(name: 'n', branch: null, shownPath: 'p', changes: ['x']).body, contains('1 changed file will be lost: x.'));
  });

  testWidgets('the dialog: clean asks plainly and runs git worktree remove; dirty needs Delete anyway and runs --force; main is never offered',
      (tester) async {
    final store = await installFakes();
    final ran = <String>[];
    var changes = '';
    SshExec.debugConnect = (h) async => SshExec.fake((cmd) async {
          ran.add(cmd);
          if (cmd.contains('status --porcelain')) return changes;
          return cmd.contains('worktree remove') ? '@@pocketrig-git-ok\n' : '';
        });
    addTearDown(() => SshExec.debugConnect = null);
    final w = Worktree('$app/.claude/worktrees/fix', 'fix/x');
    final main = Worktree(app, 'main');
    var result = <bool>[];
    await tester.pumpWidget(AppScope(
        store: store,
        child: MaterialApp(
            home: Builder(
                builder: (context) => Column(children: [
                      TextButton(
                          onPressed: () async => result.add(await deleteWorktree(context, host: homelab, repo: app, w: w, name: 'fix', agents: const ['lead'])),
                          child: const Text('delete')),
                      TextButton(
                          onPressed: () async => result.add(await deleteWorktree(context, host: homelab, repo: app, w: main, name: 'main')),
                          child: const Text('main')),
                    ])))));

    // The main checkout: no dialog, nothing run.
    await tester.tap(find.text('main'));
    await tester.pumpAndSettle();
    expect(result, [false]);
    expect(find.byType(BottomSheet), findsNothing);
    expect(ran, isEmpty);

    // Clean: a plain confirm, and no --force.
    await tester.tap(find.text('delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete fix?'), findsOneWidget);
    expect(find.textContaining('lead (agent)'), findsOneWidget);
    expect(find.text('Delete anyway'), findsNothing);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    final rm = ran.where((c) => c.contains('worktree remove')).single;
    expect(rm, contains("-- '$app/.claude/worktrees/fix'"));
    expect(rm, isNot(contains('--force')));
    expect(result.last, isTrue);

    await tester.pump(const Duration(seconds: 5)); // the toast starts to go
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300)); // and has gone (its exit)

    // Dirty: the files are named, the action is Delete anyway, and only then --force.
    ran.clear();
    changes = ' M lib/a.dart\n?? notes.txt\n';
    await tester.tap(find.text('delete'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 changed files will be lost: lib/a.dart, notes.txt.'), findsOneWidget);
    expect(ran.where((c) => c.contains('worktree remove')), isEmpty, reason: 'nothing before the confirm');
    await tester.tap(find.text('Delete anyway'));
    await tester.pumpAndSettle();
    expect(ran.where((c) => c.contains('worktree remove')).single, contains('--force -- '));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a forced delete asks again when the folder changed after the dialog listed it', (tester) async {
    final store = await installFakes();
    final ran = <String>[];
    final reads = [' M a.dart\n', ' M a.dart\n?? late.log\n', ' M a.dart\n?? late.log\n'];
    SshExec.debugConnect = (h) async => SshExec.fake((cmd) async {
          ran.add(cmd);
          if (cmd.contains('status --porcelain')) return reads.removeAt(0);
          return cmd.contains('worktree remove') ? '@@pocketrig-git-ok\n' : '';
        });
    addTearDown(() => SshExec.debugConnect = null);
    final w = Worktree('$app/.claude/worktrees/fix', 'fix/x');
    final result = <bool>[];
    await tester.pumpWidget(AppScope(
        store: store,
        child: MaterialApp(
            home: Builder(
                builder: (context) => TextButton(
                    onPressed: () async => result.add(await deleteWorktree(context, host: homelab, repo: app, w: w, name: 'fix')),
                    child: const Text('delete'))))));
    await tester.tap(find.text('delete'));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 changed file will be lost: a.dart.'), findsOneWidget);
    await tester.tap(find.text('Delete anyway'));
    await tester.pumpAndSettle();
    expect(ran.where((c) => c.contains('worktree remove')), isEmpty, reason: 'it changed: nothing is deleted yet');
    expect(find.textContaining('2 changed files will be lost: a.dart, late.log.'), findsOneWidget, reason: 'the new list is shown');
    await tester.tap(find.text('Delete anyway'));
    await tester.pumpAndSettle();
    expect(ran.where((c) => c.contains('worktree remove')).single, contains('--force -- '));
    expect(result, [true]);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  for (final stuck in [false, true]) {
    testWidgets(
        'project page: the row leaves once git has dropped the worktree${stuck ? ', and a folder that could not be emptied is said' : ''}',
        (tester) async {
      final store = await installFakes();
      var dropped = false;
      SshExec.debugConnect = (h) async => SshExec.fake((cmd) async {
            if (cmd.contains('worktree remove')) {
              dropped = true;
              return stuck ? "error: failed to delete 'x': Permission denied\n" : '@@pocketrig-git-ok\n';
            }
            if (cmd.contains('rm -rf')) return 'rm: locked/f: Permission denied\nrm: locked: Directory not empty\n';
            if (cmd.contains('status --porcelain') && !cmd.contains('worktree list')) return '';
            final out = await fakeShell(cmd);
            // git's list after the remove: the main checkout only (the first block).
            return dropped && cmd.contains('worktree list --porcelain') ? out.split('\n\n').first : out;
          });
      addTearDown(() => SshExec.debugConnect = null);
      await tester.binding.setSurfaceSize(const Size(390, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MaterialApp(home: phone(store, const ProjectScreen(path: app))));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.descendant(of: find.byType(TabStrip<int>), matching: find.text('Worktrees')));
      await tester.pumpAndSettle();
      final rows = find.byTooltip('Worktree actions').evaluate().length;
      await tester.tap(find.byTooltip('Worktree actions').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete worktree…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(rows, greaterThan(1));
      expect(find.byTooltip('Worktree actions'), findsOneWidget, reason: 'only the main checkout is left');
      if (stuck) {
        expect(find.textContaining('Couldn\'t empty $app/'), findsOneWidget, reason: 'the folder is named');
        expect(find.textContaining('rm: locked/f: Permission denied'), findsOneWidget);
        expect(find.textContaining('remove the folder yourself'), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    });
  }

  testWidgets('the worktree page has the ⋯ with Delete worktree… only on a linked worktree, never on the main checkout', (tester) async {
    final store = await installFakes();
    Widget page({required bool main}) => AppScope(
        store: store,
        child: MaterialApp(
            home: WorktreeScreen(
                worktree: Worktree(main ? app : '$app/.claude/worktrees/fix', main ? 'main' : 'fix/x'),
                isMain: main,
                projectName: 'app',
                projectPath: app,
                pr: null,
                contains: (_) => false)));
    await tester.pumpWidget(page(main: true));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byTooltip('Worktree options'), findsNothing);
    await tester.pumpWidget(page(main: false));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('Worktree options'));
    await tester.pumpAndSettle();
    expect(find.text('Delete worktree…'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
