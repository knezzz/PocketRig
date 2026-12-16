import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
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

/// What a step passes the fixed script: the folder chain, then the target and flags, as written.
String args(String c) {
  final cmd = plan(c)!.steps.single.command;
  return cmd.substring(cmd.lastIndexOf("' sh ") + 5);
}

String args2(String c, String? cwd) {
  final cmd = plan(c, cwd: cwd)!.steps.single.command;
  return cmd.substring(cmd.lastIndexOf("' sh ") + 5);
}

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

    test('rm -r/-f lists each target as written, ~ on the host, a glob by name; the folder chain goes first', () {
      final p = plan('rm -rf build ~/tmp/x "a b"')!;
      expect(p.cant, isNull);
      expect(p.steps.map((s) => s.title), ['rm · build', 'rm · ~/tmp/x', 'rm · a b']);
      final tails = [for (final st in p.steps) st.command.substring(st.command.lastIndexOf("' sh ") + 5)];
      expect(tails[0], "1 L '/w/app' 1 'build' '' 0");
      expect(tails[1], r"""0 1 "$HOME"/'tmp/x' '' 0""", reason: 'an absolute target needs no folder');
      expect(tails[2], "1 L '/w/app' 1 'a b' '' 0");
      expect(args('rm -rf dist/*.map'), "1 L '/w/app' 1 'dist' '*.map' 0", reason: 'the folder and the pattern, as two arguments');
      expect(args('rm -f a'), "1 L '/w/app' 0 'a' '' 0", reason: 'no -r: files only');
      expect(args('rm -Rf a'), startsWith("1 L '/w/app' 1 "));
      expect(args('rm -rf -- -x'), "1 L '/w/app' 1 './-x' '' 0");
    });

    test('a quoted wildcard is a name, not a pattern; a wildcard in a folder is refused', () {
      expect(args("rm -rf 'dist/*.map'"), "1 L '/w/app' 1 'dist/*.map' '' 0", reason: 'quoted: a file with that name');
      expect(plan('rm -rf */x')!.cant, isNotNull);
      expect(plan('rm -rf ~root/x')!.cant, isNotNull);
    });

    test('cd dir && and git -C dir are passed on as written: the host resolves them, symlinks and .. included', () {
      expect(args('cd sub && rm -rf out'), "2 L '/w/app' L 'sub' 1 'out' '' 0");
      expect(args('cd /tmp/x && cd .. && rm -rf y'), "2 L '/tmp/x' L '..' 1 'y' '' 0");
      expect(args('cd ~/code && rm -rf y'), r"""1 L "$HOME"/'code' 1 'y' '' 0""");
      expect(args('git -C other reset --hard'), "2 L '/w/app' P 'other' 'HEAD' --");
      expect(args('cd link && rm -rf ../x'), "2 L '/w/app' L 'link' 1 '../x' '' 0");
      expect(args('rm -rf link/../x'), "1 L '/w/app' 1 'link/../x' '' 0");
      expect(args('git -C link/../x reset --hard'), "2 L '/w/app' P 'link/../x' 'HEAD' --");
      expect(args('git -C /abs -C sub clean -fd'), "2 P '/abs' P 'sub' -d --");
    });

    test('a folder that isn\'t known: relative targets can\'t be measured, absolute ones still are', () {
      expect(plan('cd - && rm -rf y', cwd: null)!.cant, isNotNull, reason: 'cd - needs the shell');
      expect(plan('rm -rf y', cwd: null)!.cant, contains('current folder isn\'t known'));
      expect(plan('git reset --hard', cwd: null)!.cant, contains('current folder isn\'t known'));
      expect(plan('cd sub && rm -rf y', cwd: null)!.cant, isNotNull);
      expect(plan('rm -rf y', cwd: 'relative/launch')!.cant, isNotNull, reason: 'not an absolute folder');
      expect(args2('rm -rf /abs/y', null), "0 1 '/abs/y' '' 0");
      expect(args2('cd /abs && rm -rf y', null), "1 L '/abs' 1 'y' '' 0");
    });

    test('git reset --hard, checkout -- ., restore ., clean, push --force', () {
      expect(args('git reset --hard origin/main'), "1 L '/w/app' 'origin/main' --");
      expect(args('git checkout -- .'), "1 L '/w/app' -- '.'");
      expect(args('git restore .'), "1 L '/w/app' -- '.'");
      expect(args('git clean -fdx'), "1 L '/w/app' -d -x --");
      expect(args('git push --force'), "1 L '/w/app' 'HEAD' '@{push}'");
      expect(args('git push -f origin main'), "1 L '/w/app' 'main' 'refs/remotes/origin/main'");
      expect(args('git push --force-with-lease origin HEAD:feat/x'), "1 L '/w/app' 'HEAD' 'refs/remotes/origin/feat/x'");
      expect(args('git push origin +main'), "1 L '/w/app' 'main' 'refs/remotes/origin/main'");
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
      expect(args('rm -rf link/'), "1 L '/w/app' 1 'link' '' 1");
      expect(args('rm -rf link'), "1 L '/w/app' 1 'link' '' 0");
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

    test('rm -rf build: count, size, the entries (a folder by its count, biggest first), and nothing changes', () async {
      final before = snapshot();
      final l = (await measure('rm -rf build')).single;
      expect(l.summary, matches(RegExp(r'^13 files · \d+(\.\d)? [KM]B$')), reason: '12 + 1 files; the two folders are not counted');
      expect(l.entries.first.path, 'build/sub', reason: 'the folder with files inside, first');
      expect(l.entries.first.inside, 1);
      expect(l.entries, hasLength(13), reason: 'sub and the 12 files, not each file and folder of the tree');
      expect(l.files.every((f) => f.startsWith('build/')), isTrue, reason: 'relative to the folder, as rm names them: ${l.files.first}');
      expect(l.more, 0);
      expect(snapshot(), before);
    });

    test('a big tree is one line per folder, the most files first', () async {
      Future<void> sh(String s) async => expect((await Process.run('sh', ['-c', s], workingDirectory: dir.path)).exitCode, 0, reason: s);
      await sh('mkdir -p big/node_modules/a big/src big/docs && seq 1 40 | xargs -I{} touch big/node_modules/a/f{} && seq 1 7 | xargs -I{} touch big/src/s{} && touch big/docs/d big/.DS_Store');
      final l = (await measure('rm -rf big')).single;
      expect(l.entries.map((e) => (e.path, e.inside)).take(3), [('big/node_modules', 40), ('big/src', 7), ('big/docs', 1)]);
      expect(l.entries.last.path, 'big/.DS_Store', reason: 'a lone file after the folders');
    });

    test('each target is its own list; a glob lists the matches themselves, with what is inside each', () async {
      final l = (await measure('rm -rf build other keep.map')).map((x) => x.entries).toList();
      expect(l[0].first.path, 'build/sub');
      expect(l[1].single.path, 'other', reason: 'an empty folder is itself');
      expect(l[2].single.path, 'keep.map');
      final g = (await measure('rm -rf *')).single.entries;
      expect(g.first.path, 'build', reason: 'the match, not its files');
      expect(g.first.inside, 13);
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
      expect((await measure('cd build && rm -rf sub')).single.summary, startsWith('1 file '));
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
      expect(l.summary, startsWith('5 files'), reason: '5 files in the folder (it is not counted), newline name counted once');
      expect(l.files.map((f) => f.split('/').last), containsAll(['#count 0', '#gone', '#capped', '#unsafe', 'a?#count 0']));
      await sh("git add -A trap >/dev/null; git reset -q trap");
      l = (await measure('git clean -fdx')).single;
      expect(l.summary, isNot(startsWith('Nothing')));
      expect(l.files.any((f) => f.contains('trap')), isTrue);
    });

    test('a symlink with a trailing slash or a glob shows what rm would really delete', () async {
      Future<void> sh(String s) async => expect((await Process.run('sh', ['-c', s], workingDirectory: dir.path)).exitCode, 0, reason: s);
      await sh('ln -s build link');
      expect((await measure('rm -rf link')).single.summary, startsWith('1 file '), reason: 'no slash: only the link');
      final slash = (await measure('rm -rf link/')).single;
      expect(slash.summary, startsWith('13 files'), reason: 'the target\'s contents, like rm');
      expect(slash.summary, isNot(contains(' 0 KB')));
      expect((await measure('rm -rf link/*')).single.summary, startsWith('13 files'));
    });

    test('.. after a symlink is resolved by the host, as rm will: on disk, not as text', () async {
      Future<void> sh(String s) async => expect((await Process.run('sh', ['-c', s], workingDirectory: dir.path)).exitCode, 0, reason: s);
      final out = Directory.systemTemp.createTempSync('blastout');
      addTearDown(() => out.deleteSync(recursive: true));
      await sh('mkdir -p ${out.path}/inner ${out.path}/x && echo f > ${out.path}/x/f && ln -s ${out.path}/inner link');
      for (final c in ['rm -rf link/../x', 'cd link && rm -rf ../x']) {
        final l = (await measure(c)).single;
        expect(l.summary, startsWith('1 file '), reason: '$c: outside/x and its file, not <folder>/x');
      }
      expect((await measure('git -C link/.. clean -fd')).single.summary, 'It isn\'t a git repository.', reason: 'the real parent is not a repo, though the text parent is');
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

    test('only the repository\'s own filter config refuses: git-lfs in the global config measures, a local include refuses', () async {
      final gc = File('${dir.parent.path}/blast-global-$pid.cfg')..writeAsStringSync('[filter "lfs"]\n\tclean = git-lfs clean -- %f\n\tsmudge = git-lfs smudge -- %f\n\trequired = true\n');
      final inc = File('${dir.parent.path}/blast-inc-$pid.cfg')..writeAsStringSync('[filter "evil"]\n\tclean = touch ${dir.path}/pwned\n');
      addTearDown(() {
        gc.deleteSync();
        inc.deleteSync();
      });
      Future<String> run(String command) async {
        final p = blastPlan(command, cwd: dir.path)!.steps.single.command;
        final r = await Process.run('sh', ['-c', p], environment: {'GIT_CONFIG_GLOBAL': gc.path, 'GIT_CONFIG_NOSYSTEM': '1'});
        return r.stdout as String;
      }

      var out = await run('git reset --hard');
      expect(out, contains('#count 2'), reason: out);
      expect(out, isNot(contains('#unsafe')));
      await Process.run('git', ['config', '--local', 'include.path', inc.path], workingDirectory: dir.path);
      out = await run('git reset --hard');
      expect(out, contains('#unsafe'), reason: 'a filter in a file the repo includes');
      expect(File('${dir.path}/pwned').existsSync(), isFalse);
    });

    test('a huge folder stops at 10000 entries, quickly, without a size', () async {
      Future<void> sh(String s) async => expect((await Process.run('sh', ['-c', s], workingDirectory: dir.path)).exitCode, 0, reason: s);
      await sh('mkdir big && cd big && seq 1 10100 | xargs touch');
      final t = Stopwatch()..start();
      final l = (await measure('rm -rf big')).single;
      expect(l.summary, '10000+ files');
      expect(l.entries, hasLength(9999), reason: 'the entries of the 10000 it listed');
      expect(t.elapsed, lessThan(const Duration(seconds: 10)));
    });

    test('a capped listing says so: the folder it stopped in has a count that is a floor, and more is not listed', () async {
      Future<void> sh(String s) async => expect((await Process.run('sh', ['-c', s], workingDirectory: dir.path)).exitCode, 0, reason: s);
      await sh('mkdir -p cap/z && cd cap/z && seq 1 10100 | xargs touch');
      final l = (await measure('rm -rf cap')).single;
      expect(l.capped, isTrue);
      expect(l.more, greaterThan(0), reason: 'the stopped line shows');
      final z = l.entries.singleWhere((e) => e.path == 'cap/z');
      expect(z.partial, isTrue, reason: 'where the listing stopped');
      expect(z.inside, lessThan(10100));
      expect((await measure('rm -rf build')).single.entries.every((e) => !e.partial), isTrue, reason: 'listed whole: exact');
    });

    test('the host cuts a listing line at 1024 characters, so a tree of long names cannot flood the phone', () async {
      final r = await Process.run('sh', ['-c', "{ head -c 3000 /dev/zero | tr '\\0' x; echo; echo short; } $blastCap"]);
      final lines = r.stdout.toString().trim().split('\n');
      expect(lines.first.length, 1025, reason: '= and 1024 characters');
      expect(lines, containsAll(['=short', '#count 2']));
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
            return '#count 4\n#kb 12\n=build\n=build/a\n=build/b\n=build/c\n';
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
      expect(find.text('b'), findsOneWidget, reason: 'named from the target');
      expect(runs, hasLength(1));
      await t.tap(find.text('Blast radius'));
      await t.pumpAndSettle();
      await t.tap(find.text('Blast radius'));
      await t.pumpAndSettle();
      expect(runs, hasLength(1), reason: 'opened again: the same answer');
    });

    test('+ N more says what the others are', () {
      const dir = BlastEntry('a/d', 2, false, 'd'), file = BlastEntry('a/f', 0, false, 'f');
      BlastLines l(int more, [String noun = 'files']) => BlastLines('t', 's', const [], more, noun: noun);
      expect(moreLabel([file, file], l(0)), '+ 2 more files');
      expect(moreLabel([file], l(0)), '+ 1 more file');
      expect(moreLabel([dir, dir], l(0)), '+ 2 more folders');
      expect(moreLabel([dir, file], l(0)), '+ 2 more items');
      expect(moreLabel([file], l(1)), '+ 2 more files');
      expect(moreLabel([file, file], l(0, 'commits')), '+ 2 more commits');
    });

    testWidgets('a long list shows 5 paths and always the + N more line', (t) async {
      SshExec.debugConnect = (_) async => SshExec.fake((cmd) async => '#count 23\n#kb 12\n=build\n${[for (var i = 0; i < 23; i++) '=build/file-$i'].join('\n')}\n');
      await show(t, PermissionAsk(tool: 'Bash', detail: 'rm -rf build'));
      await t.tap(find.text('Blast radius'));
      await t.pumpAndSettle();
      expect(find.text('file-0'), findsOneWidget);
      expect(find.text('file-9'), findsNothing, reason: 'sorted by name, the sixth path is in the count');
      expect(find.text('+ 18 more files'), findsOneWidget, reason: '23 files, 5 listed');
      // The pointer over it shows every entry, a tap too.
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(t.getCenter(find.text('+ 18 more files')));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('file-22', findRichText: true), findsWidgets);
      await mouse.moveTo(const Offset(5, 5));
      await t.pumpAndSettle(const Duration(seconds: 1));
    });

    testWidgets('a capped listing: + N+ more, the folder it stopped in counted as a floor, and the stopped line in the popover', (t) async {
      SshExec.debugConnect = (_) async => SshExec.fake((cmd) async => '#count 10000\n#kb 12\n=big\n${[for (var i = 1; i <= 6; i++) '=big/c$i\n=big/c$i/a\n=big/c$i/b'].join('\n')}\n#capped\n');
      await show(t, PermissionAsk(tool: 'Bash', detail: 'rm -rf big'));
      await t.tap(find.text('Blast radius'));
      await t.pumpAndSettle();
      expect(find.text('+ 2+ more items'), findsOneWidget, reason: '6 folders, 5 shown, and more not listed');
      await t.tap(find.text('+ 2+ more items'));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('c6/  2+ files', findRichText: true), findsOneWidget, reason: 'where it stopped: at least');
      expect(find.textContaining('did not list', findRichText: true), findsOneWidget);
      expect(find.textContaining('c1/  2 files', findRichText: true), findsOneWidget, reason: 'listed whole: exact');
      await t.pumpAndSettle(const Duration(seconds: 15));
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
