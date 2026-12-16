import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/blast_radius.dart';
import 'package:pocket_rig/data/needs_you.dart' show PermissionAsk;
import 'package:pocket_rig/models.dart' show Host;
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/ui/blast_radius.dart';
import 'package:pocket_rig/ui/theme.dart';

import 'golden/fixtures.dart' show homelab;

BlastPlan? plan(String c, {String? cwd = '/w/app'}) => blastPlan(c, cwd: cwd);

/// [s] with every single-quoted run removed: what the host's shell would read as syntax.
String bare(String s) => s.replaceAll(RegExp(r"'(?:[^']|'\\'')*'"), '');

void main() {
  group('the parser', () {
    test('commands that are not risky get no plan', () {
      for (final c in [
        'ls -la',
        'npm test',
        'rm build/file.txt',
        'echo rm -rf build',
        'git status',
        'git push origin main',
        'git push',
        'git reset --soft HEAD~1',
        'git restore --staged .',
        'git checkout main',
        'git clean -n',
        'git commit -m "fix: reset --hard and push --force"',
        'sudo ls /root',
        'echo sudo rm -rf build',
      ]) {
        expect(plan(c), isNull, reason: c);
      }
    });

    test('rm -r/-f lists each target, relative to the folder, ~ on the host, a glob by name', () {
      final p = plan('rm -rf build ~/tmp/x "a b"')!;
      expect(p.cant, isNull);
      expect(p.steps.map((s) => s.title), ['rm · build', 'rm · ~/tmp/x', 'rm · a b']);
      expect(p.steps[0].command, contains("'/w/app/build'"));
      expect(p.steps[1].command, contains(r'"$HOME"/'));
      expect(p.steps[2].command, contains("'/w/app/a b'"));
      final g = plan('rm -rf dist/*.map')!.steps.single.command;
      expect(g, endsWith("'/w/app/dist' '*.map' 0"), reason: 'the folder and the pattern, as two arguments');
      expect(plan('rm -f a')!.steps.single.command, contains(' 0 '), reason: 'no -r: files only');
      expect(plan('rm -Rf a')!.steps.single.command, contains(' 1 '));
    });

    test('a quoted wildcard is a name, not a pattern; a wildcard in a folder is refused', () {
      expect(plan("rm -rf 'dist/*.map'")!.steps.single.command, endsWith("'/w/app/dist/*.map' '' 0"), reason: 'quoted: a file with that name');
      expect(plan('rm -rf */x')!.cant, isNotNull);
      expect(plan('rm -rf ~root/x')!.cant, isNotNull);
    });

    test('cd dir && and git -C dir move the folder', () {
      expect(plan('cd sub && rm -rf out')!.steps.single.command, contains("'/w/app/sub/out'"));
      expect(plan('cd /tmp/x && cd .. && rm -rf y')!.steps.single.command, contains("'/tmp/y'"));
      expect(plan('cd ~/code && rm -rf y')!.steps.single.command, contains(r'"$HOME"/'));
      expect(plan('git -C other reset --hard')!.steps.single.command, endsWith("'/w/app/other' 'HEAD' --"));
      expect(plan('cd - && rm -rf y', cwd: null)!.cant, isNotNull, reason: 'cd - needs the shell');
      expect(plan('rm -rf y', cwd: null)!.cant, isNotNull, reason: 'a relative path with no folder');
      expect(plan('rm -rf /abs/y', cwd: null)!.steps, isNotEmpty);
    });

    test('git reset --hard, checkout -- ., restore ., clean, push --force', () {
      expect(plan('git reset --hard origin/main')!.steps.single.command, endsWith("'/w/app' 'origin/main' --"));
      expect(plan('git checkout -- .')!.steps.single.command, endsWith("'/w/app' -- '.'"));
      expect(plan('git restore .')!.steps.single.command, endsWith("'/w/app' -- '.'"));
      expect(plan('git clean -fdx')!.steps.single.command, endsWith("'/w/app' -d -x --"));
      expect(plan('git push --force')!.steps.single.command, endsWith("'/w/app' 'HEAD' '@{push}'"));
      expect(plan('git push -f origin main')!.steps.single.command, endsWith("'/w/app' 'main' 'refs/remotes/origin/main'"));
      expect(plan('git push --force-with-lease origin HEAD:feat/x')!.steps.single.command,
          endsWith("'/w/app' 'HEAD' 'refs/remotes/origin/feat/x'"));
      expect(plan('git push origin +main')!.steps.single.command, endsWith("'main' 'refs/remotes/origin/main'"));
    });

    test('anything it can\'t follow with certainty is "can\'t measure", and nothing is built to run', () {
      for (final c in [
        r'rm -rf $(pwd)/build',
        'rm -rf `pwd`',
        'rm -rf build; echo hi',
        'rm -rf build | cat',
        'rm -rf build || true',
        'rm -rf build &',
        'rm -rf build > /dev/null',
        r'rm -rf "$HOME/x"',
        r'rm -rf my\ dir',
        'rm -rf {a,b}',
        'rm -rf "unterminated',
        'cd x; rm -rf y',
        'FOO=1 rm -rf y',
        'git -c core.fsmonitor=evil reset --hard',
        'git reset --hard; ls',
        'git push --force origin',
        'git push --force --mirror',
        'git clean -fdx -e keep',
        'git restore --source=HEAD~3 .',
        'git checkout other -- .',
        'git reset --hard --foo',
        'rm -rf link/../x',
        'rm -rf a/b/../x',
        'rm -rf ../a/../x',
        'cd link && rm -rf ../x',
        'git -C link/../x reset --hard',
        'git -C a -C ../b clean -fd',
        'sudo rm -rf build',
        'command rm -rf build',
        'env rm -rf build',
        'xargs rm -rf',
        "sh -c 'rm -rf build'",
        'git push --mirror',
        'git push --delete origin old',
        'git push origin :main',
        'git checkout -f',
        'git checkout --force main',
        'git switch -f main',
        'git switch --discard-changes main',
      ]) {
        final p = plan(c);
        expect(p, isNotNull, reason: '$c: risky, so it says so');
        expect(p!.cant, isNotNull, reason: c);
        expect(p.steps, isEmpty, reason: c);
      }
    });

    test('.. is resolved as text only where the shell does the same: cd, and a leading .. from the agent\'s folder', () {
      expect(plan('cd .. && rm -rf x')!.steps.single.command, contains("'/w/x'"));
      expect(plan('rm -rf ../x')!.steps.single.command, contains("'/w/x'"));
      expect(plan('git -C .. reset --hard')!.steps.single.command, contains("'/w'"));
      expect(plan('cd sub && rm -rf ../y')!.cant, isNotNull, reason: 'a .. after a cd is on disk');
    });

    test('the command word is matched by its basename; both diffs skip submodules', () {
      expect(plan('/bin/rm -rf x')!.steps, hasLength(1));
      expect(plan('/usr/bin/git push --force')!.steps, hasLength(1));
      expect(plan('/usr/bin/sudo /bin/rm -rf x')!.cant, isNotNull);
      final d = plan('git reset --hard')!.steps.single.command;
      expect('--ignore-submodules=all'.allMatches(d).length, greaterThanOrEqualTo(2), reason: 'both diffs (and the comment)');
    });

    test('every git script pins git down and the symlink flag follows a trailing slash', () {
      final g = plan('git reset --hard')!.steps.single.command;
      for (final want in ['GIT_NO_LAZY_FETCH=1', 'log.showSignature=false', 'core.fsmonitor=false', '--no-optional-locks', "'^filter\\.'"]) {
        expect(g, contains(want));
      }
      expect(plan('rm -rf link/')!.steps.single.command, endsWith("'/w/app/link' '' 1"));
      expect(plan('rm -rf link')!.steps.single.command, endsWith("'/w/app/link' '' 0"));
    });

    test('blastTail cuts the head of a long path, never the file name', () {
      expect(blastTail('a/b.txt'), 'a/b.txt');
      expect(blastTail('build/app/outputs/flutter-apk/output-metadata.json'), '…/flutter-apk/output-metadata.json');
      expect(blastTail('${'x' * 60}.so'), '…/${'x' * 60}.so', reason: 'one long name stays whole');
    });

    test('the command text never reaches a shell outside single quotes', () {
      const nasty = ["a; touch pwned", r'$(touch pwned)', '`touch pwned`', "it's", 'a b', '-rf', '*', '~x'];
      for (final t in nasty) {
        final q = t.contains("'") || t.contains('"') ? '"$t"' : "'$t'";
        for (final c in ['rm -rf $q', 'cd $q && rm -rf y', 'git -C $q clean -fd', 'git checkout -- $q', 'git push -f origin $q']) {
          final p = plan(c);
          for (final s in p?.steps ?? const <BlastStep>[]) {
            final b = bare(s.command);
            expect(b, isNot(contains('touch')), reason: '$c -> ${s.command}');
            expect(b, isNot(contains('pwned')), reason: '$c -> ${s.command}');
            expect(RegExp(r'[;|&<>`]').hasMatch(bare(s.command)), isFalse, reason: '$c -> ${s.command}');
          }
        }
      }
    });
  });

  group('measuring on a real folder (read-only)', () {
    late Directory dir;
    final me = Platform.environment['USER'] ?? 'me';

    String snapshot() {
      final out = <String>[];
      for (final e in dir.listSync(recursive: true, followLinks: false)) {
        final st = e.statSync();
        out.add('${e.path} ${st.size} ${st.modified.microsecondsSinceEpoch}');
      }
      return (out..sort()).join('\n');
    }

    Future<List<BlastLines>> measure(String command) async {
      final p = blastPlan(command, cwd: dir.path)!;
      expect(p.cant, isNull, reason: command);
      return measureBlast(Host.local(me), p);
    }

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('blast');
      Future<void> sh(String s) async => expect((await Process.run('sh', ['-c', s], workingDirectory: dir.path)).exitCode, 0, reason: s);
      await sh('mkdir -p build/sub other && for i in 1 2 3 4 5 6 7 8 9 10 11 12; do echo "x\$i" > build/f\$i.txt; done && echo hi > build/sub/g.txt && echo keep > keep.map && echo a > a.map && echo .h > .hidden');
      await sh('git init -q . && git config user.email a@b.c && git config user.name n && git add . && git commit -qm one && echo changed >> keep.map && echo more >> a.map && echo scratch > untracked.txt');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('rm -rf build: count, size, the first 10 listed, and nothing changes', () async {
      final before = snapshot();
      final l = (await measure('rm -rf build')).single;
      expect(l.summary, matches(RegExp(r'^15 files · \d+(\.\d)? [KM]B$')), reason: '1 dir + 1 subdir + 12 + 1 file');
      expect(l.files, hasLength(10));
      expect(l.files.every((f) => f.startsWith('build')), isTrue, reason: 'relative to the folder, as rm names them: ${l.files.first}');
      expect(l.more, 5);
      expect(snapshot(), before);
    });

    test('a glob is expanded by find on the host, dotfiles skipped like the shell does', () async {
      expect((await measure('rm -f *.map')).single.files.map((f) => f.split('/').last).toSet(), {'a.map', 'keep.map'});
      expect((await measure('rm -rf *')).single.files.any((f) => f.endsWith('.hidden')), isFalse);
      expect((await measure('rm -rf .h*')).single.files.single, endsWith('.hidden'));
      expect((await measure('rm -rf nothing-here')).single.summary, 'Nothing there.');
    });

    test('a path outside the command\'s folder stays absolute', () async {
      final l = (await measure('cd build && rm -f ${dir.path}/keep.map /etc/hosts')).toList();
      expect(l.map((x) => x.files.single), ['${dir.path}/keep.map', '/etc/hosts']);
    });

    test('cd and -C pick the folder; a missing one says so', () async {
      expect((await measure('cd build && rm -rf sub')).single.summary, startsWith('2 files'));
      expect((await measure('rm -rf gone/x')).single.summary, 'Nothing there.');
      final p = blastPlan('git -C nowhere reset --hard', cwd: dir.path)!;
      expect((await measureBlast(Host.local(me), p)).single.summary, 'That folder isn\'t there.');
    });

    test('git reset --hard, checkout -- ., clean and push --force only read', () async {
      final before = snapshot();
      final index = File('${dir.path}/.git/index').readAsBytesSync();
      var l = (await measure('git reset --hard')).single;
      expect(l.summary, startsWith('2 files changed'));
      expect(l.summary, contains('2 insertions'));
      expect(l.files.map((f) => f.split('\t').last), unorderedEquals(['a.map', 'keep.map']));
      expect((await measure('git checkout -- keep.map')).single.files.single, endsWith('keep.map'));
      expect((await measure('git restore .')).single.summary, startsWith('2 files changed'));
      l = (await measure('git clean -fd')).single;
      expect(l.files, contains('untracked.txt'), reason: 'untracked, so git clean would remove it');
      expect(l.files, isNot(contains('keep.map')));
      expect((await measure('git clean -fdx')).single.summary, matches(RegExp(r'^\d+ to remove')));
      expect((await measure('git push --force')).single.summary, startsWith('No fetched copy'), reason: 'no upstream, and it never fetches');
      expect(snapshot(), before);
      expect(File('${dir.path}/.git/index').readAsBytesSync(), index, reason: 'git wrote no index');
    });

    test('a file named like a marker cannot hide the listing (rm and git clean)', () async {
      Future<void> sh(String s) async => expect((await Process.run('sh', ['-c', s], workingDirectory: dir.path)).exitCode, 0, reason: s);
      await sh("mkdir trap && cd trap && echo x > '#count 0' && echo x > '#gone' && echo x > '#capped' && echo x > '#unsafe' && touch \"\$(printf 'a\\n#count 0')\"");
      var l = (await measure('rm -rf trap')).single;
      expect(l.summary, startsWith('6 files'), reason: 'the folder and its 5 files, newline name counted once');
      expect(l.files.map((f) => f.split('/').last), containsAll(['#count 0', '#gone', '#capped', '#unsafe', 'a?#count 0']));
      await sh("git add -A trap >/dev/null; git reset -q trap");
      l = (await measure('git clean -fdx')).single;
      expect(l.summary, isNot(startsWith('Nothing')));
      expect(l.files.any((f) => f.contains('trap')), isTrue);
    });

    test('a symlink with a trailing slash or a glob shows what rm would really delete', () async {
      Future<void> sh(String s) async => expect((await Process.run('sh', ['-c', s], workingDirectory: dir.path)).exitCode, 0, reason: s);
      await sh('ln -s build link');
      expect((await measure('rm -rf link')).single.summary, startsWith('1 files'), reason: 'no slash: only the link');
      final slash = (await measure('rm -rf link/')).single;
      expect(slash.summary, startsWith('15 files'), reason: 'the target\'s contents, like rm');
      expect(slash.summary, isNot(contains(' 0 KB')));
      expect((await measure('rm -rf link/*')).single.summary, startsWith('14 files'));
    });

    test('a git repo with a filter.* config is not measured, and the filter never runs', () async {
      Future<void> sh(String s) async => expect((await Process.run('sh', ['-c', s], workingDirectory: dir.path)).exitCode, 0, reason: s);
      await sh("echo '*.map filter=evil' > .gitattributes && git config filter.evil.clean 'touch ${dir.path}/pwned; cat'");
      final before = snapshot();
      for (final c in ['git reset --hard', 'git restore .', 'git clean -fd']) {
        expect((await measure(c)).single.summary, startsWith('Can\'t measure: the repository has a content filter'), reason: c);
      }
      expect(File('${dir.path}/pwned').existsSync(), isFalse);
      expect(snapshot(), before);
    });

    test('a huge folder stops at 10000 entries, quickly, without a size', () async {
      Future<void> sh(String s) async => expect((await Process.run('sh', ['-c', s], workingDirectory: dir.path)).exitCode, 0, reason: s);
      await sh('mkdir big && cd big && seq 1 10100 | xargs touch');
      final t = Stopwatch()..start();
      final l = (await measure('rm -rf big')).single;
      expect(l.summary, '10000+ files');
      expect(l.files, hasLength(10));
      expect(t.elapsed, lessThan(const Duration(seconds: 10)));
    });

    test('git push --force shows the remote commits HEAD lacks, from the last fetch', () async {
      Future<void> sh(String s) async => expect((await Process.run('sh', ['-c', s], workingDirectory: dir.path)).exitCode, 0, reason: s);
      // origin has two commits this checkout lacks.
      await sh('git clone -q . ../blast-origin-$pid && cd ../blast-origin-$pid && git config user.email a@b.c && git config user.name n && echo 1 > r1 && git add r1 && git commit -qm r1 && echo 2 > r2 && git add r2 && git commit -qm r2');
      await sh('git remote add origin ../blast-origin-$pid && git fetch -q origin');
      final branch = (await Process.run('git', ['rev-parse', '--abbrev-ref', 'HEAD'], workingDirectory: dir.path)).stdout.toString().trim();
      final l = (await measure('git push -f origin $branch')).single;
      Directory('${dir.parent.path}/blast-origin-$pid').deleteSync(recursive: true);
      // The clone's branch is the same name; its two commits are not in HEAD.
      expect(l.summary, '2 commits');
      expect(l.files.map((f) => f.substring(8)), ['r2', 'r1']);
    });
  });

  group('the card section', () {
    var runs = <String>[];
    setUp(() {
      BlastRadius.forget();
      runs = [];
      SshExec.debugConnect = (_) async => SshExec.fake((cmd) async {
            runs.add(cmd);
            return '#count 3\n#kb 12\n=build/a\n=build/b\n=build/c\n';
          });
    });
    tearDown(() => SshExec.debugConnect = null);

    Future<void> show(WidgetTester t, PermissionAsk ask, {String? cwd = '/w/app', String? since = 's1'}) => t.pumpWidget(MaterialApp(
          theme: buildTheme(Tokens.light, Brightness.light),
          home: Scaffold(body: SingleChildScrollView(child: BlastRadius(key: ValueKey(since), host: homelab, ask: ask, cwd: cwd, since: since))),
        ));

    testWidgets('collapsed by default, measures when opened, once per request', (t) async {
      await show(t, PermissionAsk(tool: 'Bash', detail: 'rm -rf build'));
      expect(find.text('Blast radius'), findsOneWidget);
      expect(find.text('Measuring…'), findsNothing);
      expect(runs, isEmpty, reason: 'nothing runs until it is opened');
      await t.tap(find.text('Blast radius'));
      await t.pumpAndSettle();
      expect(find.text('3 files · 12 KB'), findsOneWidget);
      expect(find.text('build/b'), findsOneWidget);
      expect(runs, hasLength(1));
      await t.tap(find.text('Blast radius'));
      await t.pumpAndSettle();
      await t.tap(find.text('Blast radius'));
      await t.pumpAndSettle();
      expect(runs, hasLength(1), reason: 'opened again: the same answer');
    });

    testWidgets('a command it can\'t parse says so, runs nothing, and a failure is one line', (t) async {
      await show(t, PermissionAsk(tool: 'Bash', detail: r'rm -rf $(pwd)/build'));
      await t.tap(find.text('Blast radius'));
      await t.pumpAndSettle();
      expect(find.textContaining('Can\'t measure: it chains'), findsOneWidget);
      expect(runs, isEmpty);

      BlastRadius.forget();
      SshExec.debugConnect = (_) async => throw Exception('no route');
      await show(t, PermissionAsk(tool: 'Bash', detail: 'rm -rf build'), since: 's2');
      await t.tap(find.text('Blast radius'));
      await t.pumpAndSettle();
      expect(find.textContaining('Can\'t measure'), findsOneWidget);
    });

    testWidgets('no section for a safe command, another tool, a question, or half a command', (t) async {
      for (final ask in [
        PermissionAsk(tool: 'Bash', detail: 'npm test'),
        PermissionAsk(tool: 'Edit', detail: 'rm -rf build'),
        PermissionAsk(detail: 'rm -rf build', permission: false),
      ]) {
        await show(t, ask);
        expect(find.text('Blast radius'), findsNothing, reason: '${ask.tool} ${ask.detail}');
      }
      await show(t, PermissionAsk(tool: 'Bash', detail: 'rm -rf build').asPartial());
      await t.tap(find.text('Blast radius'));
      await t.pumpAndSettle();
      expect(find.textContaining('Can\'t measure: only the start'), findsOneWidget);
      expect(runs, isEmpty);
    });

    testWidgets('the expander has a tap action for a screen reader', (t) async {
      final h = t.ensureSemantics();
      await show(t, PermissionAsk(tool: 'Bash', detail: 'rm -rf build'));
      final node = t.getSemantics(find.text('Blast radius'));
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      h.dispose();
    });
  });
}
