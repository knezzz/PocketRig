import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/schedules.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';

Schedule schedule({String id = 'stest', String agent = 'claude', String folder = '~/code/app', String task = 'Tidy up',
        String at = '03:00', List<int> days = const [], bool paused = false}) =>
    Schedule(id: id, agent: agent, folder: folder, task: task, at: at, days: days, paused: paused);

/// A throwaway home with stand-ins for every tool that would touch the real machine.
class Box {
  Box._(this.root);
  final Directory root;
  String get home => '${root.path}/home';
  String get bin => '${root.path}/bin';
  String get dir => '$home/.config/pocketrig/schedules';

  static Box make({Directory? under}) {
    final box = Box._((under ?? Directory.systemTemp).createTempSync('sched'));
    // macOS hands out /var/…, which `pwd -P` writes as /private/var/….
    final real = Box._(Directory(box.root.resolveSymbolicLinksSync()));
    Directory(real.dir).createSync(recursive: true);
    Directory(real.bin).createSync();
    real
      // The login shell: asked for its PATH (-lic), it answers with the stubs first; asked to run (-lc), it runs
      // without reading any login file, which would put the real launchctl ahead of the stub.
      ..tool('shell', 'case "\$1" in -lic) printf "\\n%s" "${real.bin}:/usr/bin:/bin" ;; *) exec /bin/sh -c "\$2" ;; esac')
      ..tool('launchctl', 'echo "\$*" >> "${real.root.path}/launchctl.log"; case "\$1" in bootstrap) : > "${real.root.path}/loaded" ;; '
          'bootout) rm -f "${real.root.path}/loaded" ;; print) case "\$2" in */*/*) [ -f "${real.root.path}/loaded" ] ;; esac ;; '
          'kickstart) /bin/sh "${real.dir}/run.sh" "\${2##*.}" ;; esac')
      ..tool('tmux', 'case "\$1" in has-session) [ -f "${real.root.path}/alive" ] ;; '
          'kill-session) echo "\$*" >> "${real.root.path}/killed" ;; '
          // Who is attached and how wide the window is; what its screen shows (an idle Claude, unless a test says).
          'display-message) case "\$*" in *attached*) cat "${real.root.path}/attached" 2>/dev/null || echo 0 ;; '
          '*) cat "${real.root.path}/width" 2>/dev/null || echo 120 ;; esac ;; '
          'resize-window|set-window-option) echo "\$*" >> "${real.root.path}/resized"; '
          '[ "\$1" != resize-window ] || [ ! -f "${real.root.path}/resize-fails" ] ;; '
          '-u) [ "\$2" = capture-pane ] && { cat "${real.root.path}/pane" 2>/dev/null || '
          'cat "${Directory.current.path}/test/fixtures/panes/sched_idle.txt"; exit; }; '
          'printf "%s\\n" "\$@" > "${real.root.path}/tmux.args" ;; '
          '*) printf "%s\\n" "\$@" > "${real.root.path}/tmux.args" ;; esac')
      // The watcher: never the real one.
      ..tool('curl', 'cat > /dev/null; echo "\$*" >> "${real.root.path}/curl.log"')
      ..tool('claude', 'printf "%s\\0" "\$@" > "${real.root.path}/claude.args"')
      ..tool('codex', '[ "\$1 \$2" = "login status" ] && { [ -f "${real.root.path}/signed-in" ]; exit; }; :');
    return real;
  }

  void tool(String name, String body) {
    File('$bin/$name').writeAsStringSync('#!/bin/sh\n$body\n');
    Process.runSync('chmod', ['755', '$bin/$name']);
  }

  // TZ is passed on: the parent environment is not, and the script's `date` must read the same zone as the test's DateTime.now() (it
  // did not under TZ=UTC on a machine whose own zone is another).
  Map<String, String> get env => {
        'HOME': home,
        'SHELL': '$bin/shell',
        'PATH': '$bin:/usr/bin:/bin',
        if (Platform.environment['TZ'] case final tz?) 'TZ': tz,
      };

  ProcessResult sh(List<String> args) => Process.runSync('/bin/sh', args, environment: env, includeParentEnvironment: false);

  File file(String path) => File(path.startsWith('/') ? path : '${root.path}/$path');

  /// A schedule's JSON and the script, as the app uploads them, and its project folder.
  String put(Schedule s) {
    File('$dir/run.sh').writeAsStringSync(File('host/watcher/schedule-run.sh').readAsStringSync());
    File('$dir/${s.id}.json').writeAsStringSync(jsonEncode(s.toJson()));
    final folder = s.folder.replaceFirst('~', home);
    Directory(folder).createSync(recursive: true);
    return folder;
  }

  void trust(String folder) =>
      File('$home/.claude.json').writeAsStringSync(jsonEncode({'projects': {folder: {'hasTrustDialogAccepted': true}}}));

  /// Runs the job and returns what it recorded, without the time.
  String run(String id) {
    final r = sh(['$dir/run.sh', id]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    return File('$dir/$id.last').readAsStringSync().trim().split(' ').skip(1).join(' ');
  }
}

String clock(Duration fromNow) {
  final t = DateTime.now().add(fromNow);
  return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

void main() {
  test('the launchd job: every day is one time, picked days one per day, with absolute paths', () {
    final every = schedulePlist(schedule(at: '03:05'), '/Users/me');
    expect(every, contains('<string>dev.pocketrig.schedule.stest</string>'));
    expect(every, contains('<string>/Users/me/.config/pocketrig/schedules/run.sh</string><string>stest</string>'));
    expect(every, contains('<dict><key>Hour</key><integer>3</integer><key>Minute</key><integer>5</integer></dict>'));
    expect(every, isNot(contains('Weekday')));
    final some = schedulePlist(schedule(days: [5, 1]), '/Users/a&b');
    expect(some, contains('<array><dict><key>Weekday</key><integer>1</integer>'));
    expect(some, contains('<key>Weekday</key><integer>5</integer>'));
    expect(some, contains('/Users/a&amp;b/.config'));
    // All seven days is every day.
    expect(schedule(days: [1, 2, 3, 4, 5, 6, 7]).days, isEmpty);
  });

  test('next run is on the computer\'s clock, skipping the days not picked', () {
    final thu = DateTime.utc(2026, 12, 10, 13, 45); // a Thursday
    expect(nextRun(schedule(at: '22:30'), thu), DateTime.utc(2026, 12, 10, 22, 30));
    expect(nextRun(schedule(at: '03:00'), thu), DateTime.utc(2026, 12, 11, 3));
    expect(nextRun(schedule(at: '07:00', days: [1, 3]), thu), DateTime.utc(2026, 12, 14, 7));
    expect(nextRun(schedule(at: '13:45', days: [4]), thu), DateTime.utc(2026, 12, 17, 13, 45), reason: 'now is not next');
    expect(whenText(schedule(days: [1, 3, 5], at: '07:00'), 'CET'), 'Mon, Wed, Fri 07:00 CET');
    expect(zoneText('CET', '+0100'), 'CET (UTC+1)');
    expect(zoneText('IST', '+0530'), 'IST (UTC+5:30)');
  });

  test('a schedule survives the round trip, and a file with a bad id or time is ignored', () {
    final s = schedule(task: 'Line one\n"two" \$(three)', days: [2], paused: true);
    final back = Schedule.fromJson(jsonDecode(jsonEncode(s.toJson())))!;
    expect((back.id, back.agent, back.folder, back.task, back.at, back.paused), (s.id, s.agent, s.folder, s.task, s.at, true));
    expect(back.days, [2]);
    expect(back.title, 'Line one');
    expect(Schedule.fromJson({...s.toJson(), 'id': 'a b;rm'}), isNull);
    expect(Schedule.fromJson({...s.toJson(), 'at': '25:00'}), isNull);
  });

  test('the computer\'s list: clock, zone, each job\'s state and last result', () {
    final data = parseSchedules('''
pr-now 2026-12-10T13:45 +0100 CET
pr-home /Users/me
pr-json ${jsonEncode(schedule(id: 'a', at: '03:00').toJson())}
pr-loaded
pr-last 2026-12-10T03:00 Started
pr-json ${jsonEncode(schedule(id: 'b', at: '07:00').toJson())}
pr-last 2026-12-09T07:00 Failed: folder not found
pr-json ${jsonEncode(schedule(id: 'c', at: '09:00', paused: true).toJson())}
pr-done
''');
    expect([for (final e in data.entries) (e.schedule.id, e.installed)], [('a', true), ('b', false), ('c', true)]);
    final [a, b, c] = data.entries;
    expect(lastText(a, data.now), 'Started 03:00 today');
    expect(nextText(a, data.now, data.zone), 'Fri 11 Dec 03:00 CET');
    expect(lastText(b, data.now), 'Failed: folder not found');
    expect(nextText(b, data.now, data.zone), 'Not installed on this computer');
    expect(nextText(c, data.now, data.zone), 'Paused');
    expect(lastText(c, data.now), 'Never run');
    expect(data.absolute('~/code/app'), '/Users/me/code/app');
    expect(() => parseSchedules('zsh: command not found'), throwsA(anything));
  });

  test('Documents, Desktop and Downloads are the folders macOS may keep a scheduled run out of', () {
    expect(protectedFolder('~/Documents/app'), 'Documents');
    expect(protectedFolder('/Users/me/Desktop'), 'Desktop');
    expect(protectedFolder('~/Downloads/x/y'), 'Downloads');
    for (final fine in ['~/code/app', '~/Documentsx', '~/code/Documents', '/srv/Desktop']) {
      expect(protectedFolder(fine), isNull, reason: fine);
    }
    expect(lastText(ScheduleEntry(schedule(), loaded: true, lastAt: DateTime.utc(2026, 12, 10, 3), last: 'Started, closed the previous run'),
        DateTime.utc(2026, 12, 10, 13)), 'Started 03:00 today, closed the previous run');
  });

  group('on a fake Mac', () {
    late Box box;
    setUp(() => box = Box.make());
    tearDown(() {
      SshExec.debugConnect = null;
      box.root.deleteSync(recursive: true);
    });

    /// The app's own commands, run by sh in the box.
    final sent = <String>[];
    void connect() => SshExec.debugConnect = (h) async {
          late final SshExec ssh;
          return ssh = SshExec.fake((command) async {
            sent.add(command);
            final input = ssh.fakeInput;
            ssh.fakeInput = null;
            final p = await Process.start('/bin/sh', ['-c', command], environment: box.env, includeParentEnvironment: false);
            if (input != null) p.stdin.add(utf8.encode(input));
            await p.stdin.close();
            final out = await p.stdout.transform(utf8.decoder).join();
            await p.exitCode;
            return out;
          });
        };
    final host = Host(id: 'h', name: 'homelab', address: 'x', sshUser: 'me');
    final script = File('host/watcher/schedule-run.sh').readAsStringSync();
    String plist(String id) => '${box.home}/Library/LaunchAgents/dev.pocketrig.schedule.$id.plist';

    test('the helper goes on only for a guarded folder, and leaves with the last such schedule', () async {
      connect();
      final app = '${box.home}/Library/Application Support/PocketRig/Pocket Rig Scheduler.app';
      // The zip the app ships, as sign.sh makes it (unsigned here).
      final built = '${box.root.path}/built';
      Directory('$built/Pocket Rig Scheduler.app/Contents/MacOS').createSync(recursive: true);
      File('$built/Pocket Rig Scheduler.app/Contents/MacOS/pocketrig-scheduler').writeAsStringSync('#!/bin/sh\n');
      Process.runSync('chmod', ['755', '$built/Pocket Rig Scheduler.app/Contents/MacOS/pocketrig-scheduler']);
      expect(Process.runSync('ditto', ['-c', '-k', '--keepParent', '$built/Pocket Rig Scheduler.app', '$built/h.zip']).exitCode, 0);
      loadSchedulerHelper = () async => File('$built/h.zip').readAsBytesSync();
      addTearDown(() => loadSchedulerHelper = bundledSchedulerHelper);
      box.tool('tccutil', 'echo "\$*" >> "${box.root.path}/tccutil.log"; [ -d "$app" ] && echo with-app >> "${box.root.path}/tccutil.log"');

      await saveSchedule(host, schedule(id: 'plain'), script);
      expect(Directory(app).existsSync(), isFalse);
      await saveSchedule(host, schedule(id: 'one', folder: '~/Documents/a'), script);
      await saveSchedule(host, schedule(id: 'two', folder: '${box.home}/Desktop/b'), script);
      expect(File('$app/Contents/MacOS/pocketrig-scheduler').existsSync(), isTrue);

      await deleteSchedule(host, 'one');
      expect(Directory(app).existsSync(), isTrue, reason: 'two still needs it');
      expect(box.file('tccutil.log').existsSync(), isFalse);
      await deleteSchedule(host, 'two');
      expect(Directory(app).existsSync(), isFalse);
      expect(box.file('tccutil.log').readAsLinesSync(), ['reset All dev.pocketrig.scheduler', 'with-app']);

      // Editing the last one out of the guarded folder removes it too.
      await saveSchedule(host, schedule(id: 'one', folder: '~/Downloads/c'), script);
      expect(Directory(app).existsSync(), isTrue);
      await saveSchedule(host, schedule(id: 'one'), script);
      expect(Directory(app).existsSync(), isFalse);
    }, skip: !Platform.isMacOS);

    test('save, list, pause, resume and delete leave nothing behind', () async {
      connect();
      final task = 'It\'s "quoted"\n\$(touch ${box.root.path}/pwned) `x` ;';
      await saveSchedule(host, schedule(id: 'one', task: task), script);
      await saveSchedule(host, schedule(id: 'two'), script);
      expect(box.file(plist('one')).existsSync(), isTrue);
      expect(Process.runSync('plutil', ['-lint', plist('one')]).exitCode, 0);
      expect(box.file('${box.dir}/run.sh').readAsStringSync(), script);
      expect(box.file('pwned').existsSync(), isFalse);
      // The task is the person's alone: not in any command line, in a folder and files no one else can read.
      expect(sent.join('\n'), isNot(contains('quoted')));
      int mode(String path) => FileStat.statSync(path).mode & 511;
      expect(mode(box.dir), 448 /* 700 */);
      expect(mode('${box.dir}/one.json'), 384 /* 600 */);
      expect(mode('${box.dir}/run.sh'), 448);
      expect(mode(plist('one')), 420 /* 644 */);

      var data = await readSchedules(host);
      expect(data.entries.map((e) => e.schedule.id), containsAll(['one', 'two']));
      expect(data.entries.firstWhere((e) => e.schedule.id == 'one').schedule.task, task);

      // Paused: no plist for launchd to load at the next login.
      await saveSchedule(host, schedule(id: 'one', paused: true), script);
      expect(box.file(plist('one')).existsSync(), isFalse);
      await saveSchedule(host, schedule(id: 'one'), script);
      expect(box.file(plist('one')).existsSync(), isTrue);

      box.file('${box.dir}/one.last').writeAsStringSync('2026-12-10T03:00 Started\n');
      box.file('${box.dir}/one.session').writeAsStringSync('sched-one-1\n');
      await deleteSchedule(host, 'one');
      expect(Directory(box.dir).listSync().map((f) => f.path.split('/').last), unorderedEquals(['run.sh', 'two.json']));
      await deleteSchedule(host, 'two');
      expect(Directory(box.dir).existsSync(), isFalse);
      expect(Directory('${box.home}/Library/LaunchAgents').listSync(), isEmpty);
      expect(box.file('launchctl.log').readAsStringSync(), contains('bootout'));
    });

    test('Run now runs the job whatever the time says', () async {
      connect();
      final s = schedule(id: 'now', at: clock(const Duration(hours: -3)));
      box.trust(box.put(s));
      await saveSchedule(host, s, script);
      await runScheduleNow(host, 'now');
      expect(box.file('${box.dir}/now.last').readAsStringSync(), endsWith(' Started\n'));
      expect(box.file('${box.dir}/now.now').existsSync(), isFalse);
    });

    test('a bad id is refused before anything reaches the computer', () async {
      connect();
      sent.clear();
      for (final id in ['a b', '../x', 'a;rm -rf ~', '']) {
        expect(() => scheduleDeleteScript(id), throwsArgumentError);
        expect(() => scheduleRunNowScript(id), throwsArgumentError);
        await expectLater(saveSchedule(host, schedule(id: id), script), throwsArgumentError);
      }
      expect(sent, isEmpty);
    });

    test('an edit waits out launchd still taking the old job down', () async {
      connect();
      // bootstrap fails twice (error 5), then works.
      box.tool('launchctl', 'case "\$1" in bootstrap) echo x >> "${box.root.path}/tries"; '
          '[ "\$(wc -l < "${box.root.path}/tries")" -ge 3 ] ;; esac');
      await saveSchedule(host, schedule(), script);
      expect(box.file('tries').readAsLinesSync(), hasLength(3));
    });

    test('Run now keeps the last result when the kick fails, and a stale marker does not skip the 2 hour rule', () async {
      connect();
      final s = schedule(at: clock(const Duration(hours: -3)));
      box.trust(box.put(s));
      box.file('${box.dir}/stest.last').writeAsStringSync('2026-12-09T03:00 Started\n');
      box.tool('launchctl', 'exit 1');
      await expectLater(runScheduleNow(host, s.id), throwsA(anything));
      expect(box.file('${box.dir}/stest.last').readAsStringSync(), '2026-12-09T03:00 Started\n');
      box.file('${box.dir}/stest.now').writeAsStringSync('1000\n');
      expect(box.run(s.id), startsWith('Skipped: computer was asleep'));
      expect(box.file('${box.dir}/stest.now').existsSync(), isFalse);
    });

    test('run.sh does not start when macOS keeps it out of the folder or its repository', () {
      final s = schedule(at: clock(Duration.zero));
      final folder = box.put(s);
      box.trust('${box.home}/code');
      const no = 'Failed: macOS blocked access to ~/code/app for scheduled runs';
      // The folder can't be listed.
      Process.runSync('chmod', ['000', folder]);
      expect(box.run(s.id), no);
      Process.runSync('chmod', ['755', folder]);
      // A repository git can't read: the trusted parent must not stand in for it.
      Process.runSync('git', ['init', '-q', folder]);
      box.tool('git', 'echo "fatal: Operation not permitted" >&2; exit 128');
      expect(box.run(s.id), no);
      expect(box.file('tmux.args').existsSync(), isFalse);
    });

    test('run.sh starts the agent with only the id going through tmux, the task as one argument', () {
      const task = 'Run: touch a\n\$(touch pwned) `x` "q" \'r\' ;';
      final s = schedule(task: task, at: clock(Duration.zero));
      box.trust(box.put(s));
      expect(box.run(s.id), 'Started');
      final args = box.file('tmux.args').readAsStringSync().trim().split('\n');
      expect(args.sublist(args.length - 4), ['/bin/sh', '${box.dir}/run.sh', '--exec', 'stest']);
      expect(args.join(' '), isNot(contains('touch')));

      expect(box.sh(['${box.dir}/run.sh', '--exec', s.id]).exitCode, 0);
      expect(box.file('claude.args').readAsStringSync().split('\x00'), ['--', task, '']);
      expect(box.file('${box.home}/code/app/pwned').existsSync(), isFalse);
      expect(box.sh(['${box.dir}/run.sh', '../x']).exitCode, 64);
    });

    test('run.sh runs up to two hours late and skips after that', () {
      var s = schedule(at: clock(const Duration(minutes: -119)));
      box.trust(box.put(s));
      expect(box.run(s.id), 'Started');
      s = schedule(at: clock(const Duration(hours: -3)));
      box.put(s);
      expect(box.run(s.id), 'Skipped: computer was asleep at ${s.at}');
      // A day that isn't picked: the last time it was for is days ago.
      final other = DateTime.now().weekday % 7 + 1;
      s = schedule(at: clock(Duration.zero), days: [other]);
      box.put(s);
      expect(box.run(s.id), startsWith('Skipped: computer was asleep'));
    });

    test('run.sh never starts where Claude would ask to trust the folder', () {
      final s = schedule(folder: '~/code/app/sub', at: clock(Duration.zero));
      final folder = box.put(s);
      const no = 'Failed: Claude hasn\'t been opened in this folder yet; open it there once';
      expect(box.run(s.id), no);
      expect(box.file('tmux.args').existsSync(), isFalse);
      // A trusted parent covers a plain subfolder…
      box.trust('${box.home}/code');
      expect(box.run(s.id), 'Started');
      // …but not a repository inside it.
      Process.runSync('git', ['init', '-q', '${box.home}/code/app']);
      expect(box.run(s.id), no);
      box.trust('${box.home}/code/app');
      expect(box.run(s.id), 'Started');
      Directory(folder).deleteSync(recursive: true);
      expect(box.run(s.id), 'Failed: folder not found');
    });

    test('run.sh: Codex has to be signed in, and have been opened in the folder', () {
      final s = schedule(agent: 'codex', at: clock(Duration.zero));
      final folder = box.put(s);
      expect(box.run(s.id), 'Failed: Codex is not signed in');
      box.file('signed-in').writeAsStringSync('');
      expect(box.run(s.id), 'Failed: Codex hasn\'t been opened in this folder yet; open it there once');
      Directory('${box.home}/.codex').createSync();
      box.file('${box.home}/.codex/config.toml').writeAsStringSync('model = "x"\n[projects."$folder"]\ntrust_level = "trusted"\n');
      expect(box.run(s.id), 'Started');
    });

    test('run.sh closes an idle previous run, and skips while it is working or needs the person', () {
      final s = schedule(at: clock(Duration.zero));
      box.trust(box.put(s));
      expect(box.run(s.id), 'Started');
      final session = box.file('${box.dir}/${s.id}.session').readAsStringSync().trim();
      expect(session, matches(r'^sched-stest-\d{14}$'));
      box.file('alive').writeAsStringSync('');
      const busy = 'Skipped: the previous run is still working or needs you';
      expect(box.run(s.id), busy, reason: 'open and nothing says it is idle');
      void loose(List<(String, bool)> states) => box.file('${box.home}/.config/pocketrig/loose.json').writeAsStringSync(jsonEncode([
            for (final (i, (activity, waiting)) in states.indexed)
              {'id': 'claude-$i', 'tmux': session, 'activity': activity, 'waiting': waiting, 'at': i}
          ]));
      loose([('working', false)]);
      expect(box.run(s.id), busy);
      loose([('idle', true)]);
      expect(box.run(s.id), busy);
      loose([('working', false), ('idle', false)]);
      expect(box.run(s.id), busy, reason: 'anything busy in the session counts');
      expect(box.file('killed').existsSync(), isFalse);

      loose([('idle', false)]);
      expect(box.run(s.id), 'Started, closed the previous run');
      expect(box.file('killed').readAsStringSync(), 'kill-session -t =$session\n');
      // A killed Claude may not say it ended, so the watcher is told.
      expect(box.file('curl.log').readAsStringSync(), contains('"session_id":"claude-0","hook_event_name":"SessionEnd"'));
    });

    test('run.sh leaves an idle run alone when someone is attached or its screen is not an empty prompt', () {
      final s = schedule(at: clock(Duration.zero));
      box.trust(box.put(s));
      expect(box.run(s.id), 'Started');
      final session = box.file('${box.dir}/${s.id}.session').readAsStringSync().trim();
      box.file('alive').writeAsStringSync('');
      // The watcher says idle, possibly stale: the screen and the clients have the last word.
      box.file('${box.home}/.config/pocketrig/loose.json')
          .writeAsStringSync(jsonEncode([{'id': 'c', 'tmux': session, 'activity': 'idle', 'waiting': false, 'at': 1}]));
      const open = 'Skipped: the previous run is still open';
      String screen(String name) => File('test/fixtures/panes/sched_$name.txt').readAsStringSync();

      box.file('attached').writeAsStringSync('1\n');
      expect(box.run(s.id), open, reason: 'attached');
      box.file('attached').deleteSync();
      for (final name in ['draft', 'dialog', 'working', 'background']) {
        box.file('pane').writeAsStringSync(screen(name));
        expect(box.run(s.id), open, reason: name);
      }
      box.file('pane').writeAsStringSync('');
      expect(box.run(s.id), open, reason: 'a screen that cannot be read');
      expect(box.file('killed').existsSync(), isFalse);

      // Greyed suggestion text is not a draft.
      box.file('pane').writeAsStringSync(screen('placeholder'));
      expect(box.run(s.id), 'Started, closed the previous run');
      expect(box.file('resized').existsSync(), isFalse);
      // A window a phone left narrow is widened first, so the footer can be read, and its sizing handed back.
      box.file('pane').writeAsStringSync(screen('idle'));
      box.file('width').writeAsStringSync('40\n');
      final now = box.file('${box.dir}/${s.id}.session').readAsStringSync().trim();
      box.file('${box.home}/.config/pocketrig/loose.json')
          .writeAsStringSync(jsonEncode([{'id': 'c', 'tmux': now, 'activity': 'idle', 'waiting': false, 'at': 1}]));
      box.file('resize-fails').writeAsStringSync('');
      expect(box.run(s.id), 'Started, closed the previous run');
      // Sizing is handed back even when the resize reports a failure.
      expect(box.file('resized').readAsLinesSync(), ['resize-window -t =$now: -x 120 -y 40', 'set-window-option -u -t =$now: window-size']);
    });

    test('run.sh never closes a session whose name this schedule did not make', () {
      final s = schedule(at: clock(Duration.zero));
      box.trust(box.put(s));
      box.file('alive').writeAsStringSync('');
      for (final other in ['work', 'sched-other-20261210030000', 'sched-stest-x', 'sched-stest-1-20261210030000', 'sched-stest-2026121003000*', '']) {
        box.file('${box.dir}/${s.id}.session').writeAsStringSync('$other\n');
        box.file('${box.home}/.config/pocketrig/loose.json')
            .writeAsStringSync(jsonEncode([{'id': 'c', 'tmux': other, 'activity': 'idle', 'waiting': false, 'at': 1}]));
        expect(box.run(s.id), 'Started', reason: other);
        expect(box.file('killed').existsSync(), isFalse, reason: other);
      }
    });
  }, skip: Platform.isMacOS ? false : 'plutil, launchd and osascript are macOS');
}
