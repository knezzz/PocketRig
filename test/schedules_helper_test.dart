import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/data/agent_jobs.dart';
import 'package:pocket_rig/data/loose_agents.dart';
import 'package:pocket_rig/data/schedules.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';

import 'schedules_test.dart' show Box, clock, schedule;

/// A box whose plain `tmux` is a throwaway "normal" server, with the compiled helper installed and an agent that draws
/// an idle Claude prompt, then answers each line typed at it.
class Helped {
  // Under /tmp: a unix socket's path has room for about 100 characters.
  Helped(this.tmux) : box = Box.make(under: Directory('/tmp')) {
    // run.sh's own -S calls pass through. A helper that would start a session in the normal server is written down.
    box.tool('tmux', 'case " \$* " in *" -S "*) exec $tmux "\$@" ;; esac; '
        'case " \$* " in *" new-session "*|*" start-server "*) '
        '[ -z "\${POCKETRIG_HELPER:-}" ] || echo "\$*" >>"${box.root.path}/helper-started" ;; esac; '
        'exec $tmux -S "$normal" "\$@"');
    box.tool('claude', 'echo "\$TMUX_PANE \$TMUX" > "${box.root.path}/seen"; echo \$\$ > "${box.root.path}/pid"; '
        'sleep 600 & echo ready; cat "${Directory.current.path}/test/fixtures/panes/sched_idle.txt"; '
        'while read -r l; do echo "got \$l"; done');
    final app = '${box.home}/Library/Application Support/PocketRig/Pocket Rig Scheduler.app';
    Directory('$app/Contents/MacOS').createSync(recursive: true);
    final built = Process.runSync('clang', ['-o', '$app/Contents/MacOS/pocketrig-scheduler', 'host/scheduler/scheduler.c']);
    expect(built.exitCode, 0, reason: '${built.stderr}');
    open();
    s = schedule(folder: '~/Documents/app', at: clock(Duration.zero));
    box.trust(box.put(s));
  }

  final String tmux;
  final Box box;
  late final Schedule s;
  String get normal => '${box.root.path}/n.sock';

  /// `open -n -g <app> --args <id>`: starts the app apart from the caller, and returns. [first] runs before it does.
  void open([String first = ':']) => box.tool(
      'open',
      '$tmux -S "$normal" list-sessions -F "#S" >"${box.root.path}/at-open" 2>&1; $first; '
          '"\$3/Contents/MacOS/pocketrig-scheduler" "\$5" >>"${box.root.path}/helper.log" 2>&1 &');

  ProcessResult t(List<String> args) => Process.runSync(tmux, ['-u', '-S', normal, ...args]);
  String screen(String name) => '${t(['capture-pane', '-p', '-t', '=$name:']).stdout}';
  String get sessions => '${t(['list-sessions', '-F', '#S']).stdout}'.trim();
  String get server => '${t(['display-message', '-p', '#{pid}']).stdout}'.trim();
  String _read(String name) => box.file('${box.dir}/$name').existsSync() ? box.file('${box.dir}/$name').readAsStringSync().trim() : '';
  String get session => _read('stest.session');
  String get last => _read('stest.last');

  /// What the launchd job does.
  void job() {
    final r = Process.runSync('/bin/sh', ['${box.dir}/run.sh', s.id],
        environment: {...box.env, 'POCKETRIG_POLL': '0.2'}, includeParentEnvironment: false);
    expect(r.exitCode, 0, reason: '${r.stderr}');
  }

  Future<void> until(bool Function() done, String what) async {
    for (var i = 0; i < 150 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final log = box.file('helper.log');
    expect(done(), isTrue, reason: '$what; last: $last; ${log.existsSync() ? log.readAsStringSync() : ''}');
  }

  /// Ends the throwaway servers and removes the box.
  void remove() {
    t(['kill-server']);
    for (final f in Directory(box.dir).listSync().where((f) => f.path.endsWith('.sock'))) {
      Process.runSync(tmux, ['-S', f.path, 'kill-server']);
    }
    box.root.deleteSync(recursive: true);
  }
}

/// The helper's run, for real but for macOS's permission: the compiled helper, and tmux on throwaway sockets only.
void main() {
  final tmux = ['/opt/homebrew/bin/tmux', '/usr/local/bin/tmux'].where((p) => File(p).existsSync()).firstOrNull;
  final skip = !Platform.isMacOS || tmux == null;
  const timeout = Timeout(Duration(minutes: 2));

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
    final h = Helped(tmux!);
    addTearDown(h.remove);
    final box = h.box;
    h.job();
    await h.until(() => h.session.isNotEmpty && h.last.contains('Started'), 'started');
    final name = h.session;
    expect(name, matches(RegExp(r'^sched-stest-\d{14}$')));
    await h.until(() => h.screen(name).contains('ready'), 'the mirror shows the run');
    // No server was running: the job, not the helper, started the normal one, and its placeholder became the mirror.
    expect(box.file('at-open').readAsStringSync().trim(), 'pocketrig-hold-stest');
    expect(h.sessions, name);

    // The agent was told about the mirror pane, so hooks, Needs you and typed answers land where the app looks.
    String shown(String format) => '${h.t(['display-message', '-p', '-t', '=$name:', format]).stdout}'.trim();
    final [seenPane, seenTmux] = box.file('seen').readAsStringSync().trim().split(' ');
    expect(seenPane, shown('#{pane_id}'));
    expect(seenTmux, contains('${box.root.path}/n.sock,'));
    expect('\$${seenTmux.split(',').last}', shown('#{session_id}'));
    // With no watcher and a daemon that can't tell what is behind the pane, the app still lists it, as itself.
    SshExec.debugConnect = (_) async => SshExec.fake((c) async => '${box.sh(['-c', c]).stdout}');
    addTearDown(() => SshExec.debugConnect = null);
    final host = Host(id: 'h', name: 'mac', address: 'x', sshUser: 'me');
    final daemon = OpenRigClient(host,
        httpClient: MockClient((_) async => http.Response(
            '[{"id":"d","status":"active","tmuxSession":"$name","activeCommand":"tmux","runtimeHint":"unknown","cwd":"/"}]', 200)));
    final listedAgents = await loadLooseAgents(host, daemon, const [], onJobs: (_) {});
    final agent = listedAgents.single;
    expect((agent.name, agent.runtime, agent.cwd, agent.tmuxPane), (name, 'claude-code', '${box.home}/Documents/app', shown('#{pane_id}')));
    h.t(['send-keys', '-t', '=$name:', 'hello', 'Enter']);
    await h.until(() => h.screen(name).contains('got hello'), 'keys reach the run');

    // "Is it in this session": the pane counts as the agent's process, so its jobs are listed and can be stopped.
    final claude = box.file('pid').readAsStringSync().trim();
    final listed = box.sh(['-c', AgentJob.script(name)]);
    final jobPid = RegExp(r'^J\t(\d+)\t.*sleep 600', multiLine: true).firstMatch('${listed.stdout}')?.group(1);
    expect(jobPid, isNotNull, reason: '${listed.stdout}${listed.stderr}');
    final stopped = box.sh(['-c', AgentJob.stopScript(int.parse(jobPid!), session: name)]);
    expect(AgentJob.stillRunning('${stopped.stdout}'), 0, reason: '${stopped.stdout}');

    // Closing the mirror ends the run, and the helper with it.
    h.t(['kill-session', '-t', '=$name']);
    await h.until(() => Process.runSync('kill', ['-0', claude]).exitCode != 0, 'the run ended');
    await h.until(() => !Directory(box.dir).listSync().any((f) => f.path.endsWith('.sock')), 'the socket is gone');
  }, skip: skip, timeout: timeout);

  test('the next day, closing yesterday\'s run never leaves the helper to start the normal server', () async {
    final h = Helped(tmux!);
    addTearDown(h.remove);
    h.job();
    await h.until(() => h.last.contains('Started'), 'day one');
    final first = h.session, server = h.server;
    await h.until(() => h.screen(first).contains('manual mode'), 'its prompt is drawn');
    expect(h.sessions, first, reason: 'yesterday\'s mirror is all the server has');
    h.box.file('${h.box.home}/.config/pocketrig/loose.json')
        .writeAsStringSync('[{"id":"c","tmux":"$first","activity":"idle","waiting":false,"at":1}]');
    // The session name carries the second it started in.
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    h.job();
    await h.until(() => h.last.endsWith('Started, closed the previous run'), 'day two');
    expect(h.session, isNot(first));
    expect(h.sessions, h.session);
    expect(h.server, server, reason: 'the same server: it was never left empty');
    expect(h.box.file('helper-started').existsSync(), isFalse);
  }, skip: skip, timeout: timeout);

  test('with the placeholder gone the helper gives up rather than start a server', () async {
    final h = Helped(tmux!);
    addTearDown(h.remove);
    h.open('$tmux -S "${h.normal}" kill-server');
    h.job();
    await h.until(() => h.last.contains('Failed'), 'gave up');
    expect(h.last, endsWith('Failed: the tmux session for this run closed while it started. Press Run now.'));
    expect(h.t(['list-sessions']).exitCode, isNot(0), reason: 'no server');
    expect(h.box.file('helper-started').existsSync(), isFalse);
    expect(h.box.file('pid').existsSync(), isFalse, reason: 'no agent');
  }, skip: skip, timeout: timeout);
}
