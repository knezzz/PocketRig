import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/git_status.dart';
import 'package:pocket_rig/data/projects.dart' show shQuote;
import 'package:pocket_rig/ssh/ssh_exec.dart';


void main() {
  group('with a real repo (a temp one, never a real one)', () {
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
      tmp = await Directory.systemTemp.createTemp('pr-wt-missing');
      repo = '${tmp.resolveSymbolicLinksSync()}/app';
      await sh(tmp.path, 'git init -q -b main app');
      await sh(repo, 'git -c user.email=t@t -c user.name=t commit -q --allow-empty -m one');
    });
    tearDown(() => tmp.delete(recursive: true));

    test('a worktree whose folder was deleted by hand is not listed, and nothing is pruned in the repo', () async {
      final keep = await ssh.addWorktree(repo, 'feat/keep');
      final path = await ssh.addWorktree(repo, 'feat/gone');
      Directory(path).deleteSync(recursive: true); // by hand, not through git
      var list = await ssh.worktrees(repo);
      expect(list.map((w) => w.path), isNot(contains(path)), reason: 'git lists it, its folder is gone');
      expect(list.map((w) => w.path), contains(keep), reason: 'the others are untouched');
      expect(list.first.path, repo, reason: 'the main checkout stays first');
      expect(await sh(repo, 'git worktree list --porcelain'), contains(path), reason: 'git\'s own record is left alone');
      expect(await sh(repo, 'git branch --list feat/gone'), contains('feat/gone'), reason: 'the branch stays');
      Directory(keep).deleteSync(recursive: true);
      list = await ssh.worktrees(repo); // the next refresh
      expect(list.map((w) => w.path), [repo]);
    });
  });

  test('missing reads from git\'s prunable line or the script\'s missing marker', () {
    final list = Worktree.parse('worktree /r\nHEAD a\nbranch refs/heads/main\nchanged 0\n\n'
        'worktree /r/w1\nHEAD b\nbranch refs/heads/w1\nprunable gitdir file points to non-existent location\n\n'
        'worktree /r/w2\nmissing 1\nHEAD c\nbranch refs/heads/w2\n');
    expect([for (final w in list) w.missing], [false, true, true]);
  });
}
