import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';

// The wrapper run by a real /bin/sh with a pipe for stdin, as sshd runs an exec channel: closing the pipe is closing the channel.
Future<bool> alive(String pattern) async => (await Process.run('/bin/sh', ['-c', 'pgrep -f "$pattern" >/dev/null'])).exitCode == 0;

Future<Process> start(String command, [String shell = '/bin/sh']) => Process.start('/bin/sh', ['-c', diesWithChannel(command, shell: shell)]);

void main() {
  test('a command that ends by itself returns its output, and what it left running is not killed', () async {
    final p = await start('echo hi; nohup sleep 7733.1 >/dev/null 2>&1 & echo done');
    final out = await p.stdout.transform(utf8.decoder).join();
    expect(out, 'hi\ndone\n');
    await p.stdin.close(); // the channel closes
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(await alive('sleep 7733.1'), isTrue, reason: 'it had already exited: the watcher leaves its children alone');
    await Process.run('/bin/sh', ['-c', 'pkill -f "sleep 7733.1"; true']);
  });

  test('a closed channel stops a command that is still running (an exec, and a pipeline with children)', () async {
    for (final (cmd, pat) in [('exec sleep 7734.2', 'sleep 7734.2'), ('sleep 7735.3; echo after', 'sleep 7735.3'), ('(sleep 7736.4 | cat)', 'sleep 7736.4')]) {
      final p = await start(cmd);
      unawaited(p.stdout.drain<void>());
      unawaited(p.stderr.drain<void>());
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(await alive(pat), isTrue, reason: '$cmd runs');
      await p.stdin.close();
      await p.exitCode.timeout(const Duration(seconds: 5));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(await alive(pat), isFalse, reason: '$cmd died with its channel');
    }
  });

  // Linux hosts' /bin/sh is dash: no job control without a tty, so the group kill falls back to the command and its children.
  test('the same under dash', () async {
    if (!File('/bin/dash').existsSync()) return;
    for (final (cmd, pat) in [('exec sleep 7737.5', 'sleep 7737.5'), ('sleep 7738.6; echo after', 'sleep 7738.6')]) {
      final p = await start(cmd, '/bin/dash');
      unawaited(p.stdout.drain<void>());
      unawaited(p.stderr.drain<void>());
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(await alive(pat), isTrue, reason: '$cmd runs');
      await p.stdin.close();
      await p.exitCode.timeout(const Duration(seconds: 5));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(await alive(pat), isFalse, reason: '$cmd died with its channel under dash');
    }
  });

  test('quoting survives: single quotes, dollar signs and spaces reach the command as written', () async {
    final p = await start("printf '%s|' \"it's \$HOME\" 'a b'");
    final out = await p.stdout.transform(utf8.decoder).join();
    expect(out, "it's ${Platform.environment['HOME']}|a b|");
    await p.stdin.close();
  });
}
