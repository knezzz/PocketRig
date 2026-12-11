import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/agent_jobs.dart';

import 'schedules_test.dart' show Box, clock, schedule;

/// The helper's run, for real but for macOS's permission: the compiled helper, and tmux on throwaway sockets only.
void main() {
  final tmux = ['/opt/homebrew/bin/tmux', '/usr/local/bin/tmux'].where((p) => File(p).existsSync()).firstOrNull;
  final skip = !Platform.isMacOS || tmux == null;

  group('blocked folders', () {
    late Box box;
    setUp(() => box = Box.make());
    tearDown(() => box.root.deleteSync(recursive: true));

    String lastOf(ProcessResult r) {
      expect(r.exitCode, 0, reason: '${r.stderr}');
      return File('${box.dir}/stest.last').readAsStringSync().trim().split(' ').skip(1).join(' ');
    }

    test('the failed run says what to do, with and without the helper', () {
      final s = schedule(folder: '~/Documents/app', at: clock(Duration.zero));
      final folder = box.put(s);
      Process.runSync('chmod', ['000', folder]);
      addTearDown(() => Process.runSync('chmod', ['755', folder]));
      expect(box.run(s.id),
          'Failed: macOS blocked access to ~/Documents/app. Move the project out of Documents, Desktop and Downloads, or update PocketRig and save the schedule again.');
      final helped = Process.runSync('/bin/sh', ['${box.dir}/run.sh', s.id],
          environment: {...box.env, 'POCKETRIG_HELPER': '1'}, includeParentEnvironment: false);
      expect(lastOf(helped), startsWith('Failed: macOS needs your OK for ~/Documents/app. Press Run now while at that Mac and click Allow.'));
    }, skip: !Platform.isMacOS);

    test('a question nobody answers is recorded, not waited on forever', () {
      final s = schedule(folder: '~/Documents/app', at: clock(Duration.zero));
      box.put(s);
      box.tool('ls', 'sleep 20');
      final started = DateTime.now();
      final r = Process.runSync('/bin/sh', ['${box.dir}/run.sh', s.id],
          environment: {...box.env, 'POCKETRIG_HELPER': '1', 'POCKETRIG_ASK_TICKS': '40'}, includeParentEnvironment: false);
      expect(DateTime.now().difference(started), lessThan(const Duration(seconds: 18)));
      expect(lastOf(r), startsWith('Failed: macOS needs your OK for ~/Documents/app.'));
      expect(box.file('tmux.args').existsSync(), isFalse, reason: 'nothing was started');
    }, skip: !Platform.isMacOS);
  });

  test('a run in a guarded folder goes through the helper into its own server, mirrored under the usual name', () async {
    // Under /tmp: a unix socket's path has room for about 100 characters.
    final box = Box.make(under: Directory('/tmp'));
    final normal = '${box.root.path}/n.sock';
    ProcessResult t(List<String> args) => Process.runSync(tmux!, ['-u', '-S', normal, ...args]);
    addTearDown(() {
      t(['kill-server']);
      for (final f in Directory(box.dir).listSync().where((f) => f.path.endsWith('.sock'))) {
        Process.runSync(tmux!, ['-S', f.path, 'kill-server']);
      }
      box.root.deleteSync(recursive: true);
    });
    // run.sh's plain `tmux` is the throwaway "normal" server; its own -S calls pass through.
    box.tool('tmux', 'case " \$* " in *" -S "*) exec $tmux "\$@" ;; *) exec $tmux -S "$normal" "\$@" ;; esac');
    box.tool('claude', 'echo "\$TMUX_PANE \$TMUX" > "${box.root.path}/seen"; echo \$\$ > "${box.root.path}/pid"; '
        'sleep 600 & echo ready; while read -r l; do echo "got \$l"; done');
    final app = '${box.home}/Library/Application Support/PocketRig/Pocket Rig Scheduler.app';
    Directory('$app/Contents/MacOS').createSync(recursive: true);
    final built = Process.runSync('clang', ['-o', '$app/Contents/MacOS/pocketrig-scheduler', 'host/scheduler/scheduler.c']);
    expect(built.exitCode, 0, reason: '${built.stderr}');
    // `open -n -g <app> --args <id>`: starts the app apart from the caller, and returns.
    box.tool('open', '$tmux -S "$normal" list-sessions -F "#S" >"${box.root.path}/at-open" 2>&1; '
        '"\$3/Contents/MacOS/pocketrig-scheduler" "\$5" >"${box.root.path}/helper.log" 2>&1 &');

    final s = schedule(folder: '~/Documents/app', at: clock(Duration.zero));
    box.trust(box.put(s));
    final job = Process.runSync('/bin/sh', ['${box.dir}/run.sh', s.id],
        environment: {...box.env, 'POCKETRIG_POLL': '0.2'}, includeParentEnvironment: false);
    expect(job.exitCode, 0, reason: '${job.stderr}');

    Future<void> until(bool Function() done, String what) async {
      for (var i = 0; i < 150 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(done(), isTrue, reason: '$what ${box.file('helper.log').readAsStringSync()}');
    }

    final session = File('${box.dir}/stest.session');
    await until(() => session.existsSync() && File('${box.dir}/stest.last').existsSync(), 'started');
    final name = session.readAsStringSync().trim();
    expect(name, matches(RegExp(r'^sched-stest-\d{14}$')));
    String screen() => '${t(['capture-pane', '-p', '-t', '=$name:']).stdout}';
    await until(() => screen().contains('ready'), 'the mirror shows the run');
    // No server was running: the job, not the helper, started the normal one, and the placeholder is gone again.
    expect(box.file('at-open').readAsStringSync().trim(), 'pocketrig-hold-stest');
    expect('${t(['list-sessions', '-F', '#S']).stdout}'.trim(), name);

    // The agent was told about the mirror pane, so hooks, Needs you and typed answers land where the app looks.
    final pane = '${t(['display-message', '-p', '-t', '=$name:', '#{pane_id}']).stdout}'.trim();
    final [seenPane, seenTmux] = box.file('seen').readAsStringSync().trim().split(' ');
    expect(seenPane, pane);
    expect(seenTmux, contains('${box.root.path}/n.sock,'));
    t(['send-keys', '-t', '=$name:', 'hello', 'Enter']);
    await until(() => screen().contains('got hello'), 'keys reach the run');

    // "Is it in this session": the pane counts as the agent's process, so its jobs are listed and can be stopped.
    final claude = box.file('pid').readAsStringSync().trim();
    final listed = box.sh(['-c', AgentJob.script(name)]);
    final jobPid = RegExp(r'^J\t(\d+)\t.*sleep 600', multiLine: true).firstMatch('${listed.stdout}')?.group(1);
    expect(jobPid, isNotNull, reason: '${listed.stdout}${listed.stderr}');
    final stopped = box.sh(['-c', AgentJob.stopScript(int.parse(jobPid!), session: name)]);
    expect(AgentJob.stillRunning('${stopped.stdout}'), 0, reason: '${stopped.stdout}');

    // Closing the mirror ends the run, and the helper with it.
    t(['kill-session', '-t', '=$name']);
    await until(() => Process.runSync('kill', ['-0', claude]).exitCode != 0, 'the run ended');
    await until(() => !Directory(box.dir).listSync().any((f) => f.path.endsWith('.sock')), 'the socket is gone');
  }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));
}
