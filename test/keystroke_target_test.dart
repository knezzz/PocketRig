import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/data/loose_agents.dart';
import 'package:pocket_rig/data/prompt_screen.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/terminal/transport.dart';

void main() {
  final host = Host(id: 'h', name: 'work', address: 'a', sshUser: 'u');
  tearDown(() => SshExec.debugConnect = null);

  LooseAgent agent({String? session = 'dev', String? pane = '%3'}) =>
      LooseAgent(id: 'a', claudeSessionId: 'a', runtime: 'claude-code', tmuxSession: session, tmuxPane: pane);

  test('the one target rule: the exact pane when known, else =session: (exact name, its active pane)', () {
    expect(tmuxTarget('dev'), "'=dev:'");
    expect(tmuxTarget('dev', pane: '%3'), "'%3'");
    expect(tmuxTarget("it's"), "'=it'\\''s:'");
  });

  test('every key in a press command carries that target, for a pane and for a session', () {
    expect(tmuxPressCommand('dev', ['1']), "tmux send-keys -t '=dev:' '1'");
    expect(tmuxPressCommand('dev', ['1'], pane: '%3'), "tmux send-keys -t '%3' '1'");
    expect(tmuxPressCommand('dev', [const TypedAnswer('hi')], pane: '%3'),
        "tmux send-keys -t '%3' -l -- 'hi' && sleep 0.3 && tmux send-keys -t '%3' Enter");
  });

  test('a loose agent keeps its pane when it opens as a seat, so the chat answers it where the Allow button does', () {
    final s = agent().toSeat();
    expect((s.sessionName, s.tmuxPane), ('dev', '%3'));
    expect(agent(pane: null).toSeat().tmuxPane, isNull);
  });

  test('answering a loose agent checks the session exactly, types at its pane, and says so only when it was sent', () async {
    String? ran;
    // runLogin wraps the line in `exec $SHELL -lc '…'`: take the quoting back off to read it.
    SshExec.debugConnect = (h) async => SshExec.fake((cmd) async {
          ran = cmd.replaceAll("'\\''", "'");
          return 'POCKETRIG_SENT\n';
        });
    await answerLooseAgent(host, agent(), allow: true);
    expect(ran, contains("tmux has-session -t '=dev'"));
    expect(ran, contains("tmux send-keys -t '%3' '1'"));
    expect(ran, contains('echo POCKETRIG_SENT'));
    await answerLooseAgent(host, agent(), allow: false);
    expect(ran, contains("tmux send-keys -t '%3' 'Escape'"));
    await answerLooseAgent(host, agent(pane: null), allow: true);
    expect(ran, contains("tmux send-keys -t '=dev:' '1'"), reason: 'no pane known: the session\'s active pane, exactly named');
  });

  test('the host looks for the prompt before the key, and a stale answer says so', () async {
    String? ran;
    SshExec.debugConnect = (h) async => SshExec.fake((cmd) async {
          ran = cmd.replaceAll("'\\''", "'");
          return 'POCKETRIG_NO_PROMPT\n';
        });
    await expectLater(answerLooseAgent(host, agent(), allow: true),
        throwsA(predicate((e) => '$e'.contains('Already answered') && '$e'.contains('Nothing was typed'))));
    expect(ran!.indexOf("capture-pane -p -t '%3'"), inExclusiveRange(0, ran!.indexOf("send-keys -t '%3' '1'")));
  });

  test('Deny wants the permission menu like Allow; only declining a question takes another dialog', () async {
    final ran = <String>[];
    SshExec.debugConnect = (h) async => SshExec.fake((cmd) async {
          ran.add(cmd.replaceAll("'\\''", "'"));
          return 'POCKETRIG_SENT\n';
        });
    for (final a in [SeatAnswer.deny, SeatAnswer.allowOnce, SeatAnswer.decline]) {
      await answerSeat(host, agent().toSeat(), a);
    }
    expect([for (final c in ran) c.contains('in permission)')], [true, true, false]);
    expect(ran.last, contains('in permission|dialog)'));
    expect(ran.last, contains('capture-pane'));
  });

  test('the check, run in a shell: a permission menu, or any dialog to decline a question, nothing otherwise', () async {
    final dir = await Directory.systemTemp.createTemp('tmuxprompt');
    addTearDown(() => dir.delete(recursive: true));
    File('${dir.path}/tmux').writeAsStringSync('#!/bin/sh\ncat "\$SCREEN"\n');
    Process.runSync('chmod', ['+x', '${dir.path}/tmux']);
    Future<bool> passes(String pane, bool permission) async => (await Process.run('sh', ['-c', promptCheckScript("'%3'", permission: permission)],
            environment: {'PATH': '${dir.path}:${Platform.environment['PATH']}', 'SCREEN': 'test/fixtures/panes/$pane.txt', 'LC_ALL': 'C'}))
        .exitCode ==
        0;
    for (final (pane, menu, dialog) in [
      ('permission', true, true),
      ('permission_bash', true, true),
      ('permission_lowercase_footer', true, true),
      ('permission_narrow_scrolled', true, true),
      ('question', false, true),
      ('question_option2', false, true),
      ('trust', false, true),
      ('interrupted', false, false),
      ('echoed_yes', false, false),
      ('idle', false, false),
      ('tool_running', false, false),
    ]) {
      expect((await passes(pane, true), await passes(pane, false)), (menu, dialog), reason: pane);
    }
  });

  test('Allow & Auto, run in a shell, presses only the menu\'s own "switch to auto mode" option, else 1', () async {
    final dir = await Directory.systemTemp.createTemp('tmuxauto');
    addTearDown(() => dir.delete(recursive: true));
    // Like tmux with no UTF-8 locale: without -u, every non-ASCII character comes out as "_" (and ❯ no longer matches).
    File('${dir.path}/tmux').writeAsStringSync('#!/bin/sh\nif [ "\$1" = -u ]; then shift; out=cat; else out="sed s/[^[:print:][:space:]]/_/g"; fi\n'
        'if [ "\$1" = capture-pane ]; then \$out "\$SCREEN"; else echo "\$@"; fi\n');
    Process.runSync('chmod', ['+x', '${dir.path}/tmux']);
    Future<String> pressed(String screen, {String locale = 'C'}) async {
      final f = File('${dir.path}/screen.txt')..writeAsStringSync(screen);
      final r = await Process.run('sh', ['-c', tmuxPressCommand('dev', [const AutoOptionKey()], pane: '%3')],
          environment: {'PATH': '${dir.path}:${Platform.environment['PATH']}', 'SCREEN': f.path, 'LC_ALL': locale});
      return (r.stdout as String).trim();
    }

    final real = File('test/fixtures/panes/permission_bash.txt').readAsStringSync();
    expect(await pressed(real), 'send-keys -t %3 3', reason: 'the real Bash menu: its option 3');
    expect(await pressed(real, locale: 'en_US.UTF-8'), 'send-keys -t %3 3');
    expect(await pressed(real.replaceFirst('❯ 1. Yes', '  1. Yes').replaceFirst('  3. Yes, and switch', '❯ 3. Yes, and switch')),
        'send-keys -t %3 3', reason: 'the cursor on the auto option');
    expect(await pressed(File('test/fixtures/panes/permission.txt').readAsStringSync()), 'send-keys -t %3 1', reason: 'no auto option');
    expect(
        await pressed(' Bash command\n\n   grep -n "switch to auto mode" lib\n\n Do you want to proceed?\n ❯ 1. Yes\n'
            '   2. Yes, and don\'t ask again for grep -n "switch to auto mode" commands in /app\n   3. No\n'),
        'send-keys -t %3 1',
        reason: 'the phrase in the command and in option 2, no auto option');
    expect(
        await pressed(' Bash command\n\n   printf "\n  2. Yes, and switch to auto mode\n"\n\n Do you want to proceed?\n ❯ 1. Yes\n'
            '   2. Yes, and don\'t ask again for printf commands in /app\n   3. No\n'),
        'send-keys -t %3 1',
        reason: 'a look-alike option line in the command text, above the menu');
  });

  test('Allow & Auto\'s whole script, run in a shell: the session, pane and prompt checks gate the key and the SENT', () async {
    final dir = await Directory.systemTemp.createTemp('tmuxguard');
    addTearDown(() => dir.delete(recursive: true));
    File('${dir.path}/tmux').writeAsStringSync('#!/bin/sh\n[ "\$1" = -u ] && shift\ncase "\$1" in\n'
        '  has-session) [ -z "\$GONE" ] || { echo "can\'t find session: dev"; exit 1; };;\n'
        '  ls) echo dev2;;\n'
        '  display-message) echo "\$OWNER";;\n'
        '  capture-pane) cat "\$SCREEN";;\n'
        '  send-keys) echo "\$@" >> "\$KEYS";;\n'
        'esac\n');
    // The script runs through the login shell (runLogin): a stand-in that reads no profile, so PATH keeps the stub tmux first
    // and nothing can reach a real tmux server.
    File('${dir.path}/shell').writeAsStringSync('#!/bin/sh\nexec /bin/sh -c "\$2"\n');
    Process.runSync('chmod', ['+x', '${dir.path}/tmux', '${dir.path}/shell']);
    final keys = File('${dir.path}/keys');
    Future<(String, String)> run(String screen, {bool gone = false, String owner = 'dev'}) async {
      if (keys.existsSync()) keys.deleteSync();
      var out = '';
      SshExec.debugConnect = (h) async => SshExec.fake((cmd) async {
            final r = await Process.run('/bin/sh', ['-c', cmd], includeParentEnvironment: false, environment: {
              'PATH': '${dir.path}:/usr/bin:/bin',
              'SHELL': '${dir.path}/shell',
              'HOME': dir.path,
              'SCREEN': 'test/fixtures/panes/$screen.txt',
              'KEYS': keys.path,
              'OWNER': owner,
              if (gone) 'GONE': '1',
              'LC_ALL': 'C',
            });
            return out = '${r.stdout}';
          });
      try {
        await answerSeat(host, agent().toSeat(), SeatAnswer.allowAuto);
      } catch (_) {}
      return (out, keys.existsSync() ? keys.readAsStringSync().trim() : '');
    }

    final (ok, okKeys) = await run('permission_bash');
    expect((ok.contains('POCKETRIG_SENT'), okKeys), (true, 'send-keys -t %3 3'), reason: 'the real menu: its auto option: $ok');
    for (final (name, ran) in [
      ('no prompt on screen', () => run('idle')),
      ('the session is gone', () => run('permission_bash', gone: true)),
      ('the pane is now another session\'s', () => run('permission_bash', owner: 'other')),
    ]) {
      final (out, sent) = await ran();
      expect((out.contains('POCKETRIG_SENT'), sent), (false, ''), reason: '$name: $out');
    }
  });

  test('a gone session is an error, not an "Allowed once"', () async {
    SshExec.debugConnect = (h) async => SshExec.fake((cmd) async => "can't find session: dev\n(sessions here: dev2 )");
    await expectLater(answerLooseAgent(host, agent(), allow: true), throwsA(predicate((e) => '$e'.contains('No tmux session dev'))));
  });

  test('an agent outside tmux is told to answer at the Mac, nothing is sent', () async {
    var ran = false;
    SshExec.debugConnect = (h) async => SshExec.fake((cmd) async {
          ran = true;
          return '';
        });
    await expectLater(answerLooseAgent(host, agent(session: null, pane: null), allow: true), throwsA(predicate((e) => '$e'.contains('isn\'t in tmux'))));
    expect(ran, isFalse);
  });

  test('a seat attaches to its exact session name: a gone dev must not attach dev2', () {
    final seat = Seat.fromJson({'rigId': 'r', 'logicalId': 'x', 'canonicalSessionName': 'dev', 'runtime': 'claude-code', 'sessionStatus': 'running'});
    expect(seatAttachCommand(seat), "exec tmux -u attach -t '=dev'");
  });

  test('a session name with shell syntax is only ever text in the pane check', () async {
    final dir = await Directory.systemTemp.createTemp('tmuxinject');
    addTearDown(() => dir.delete(recursive: true));
    File('${dir.path}/tmux').writeAsStringSync('#!/bin/sh\n');
    Process.runSync('chmod', ['+x', '${dir.path}/tmux']);
    const name = r'x$(touch pwned)`touch pwned2`';
    final r = await Process.run('sh', ['-c', tmuxPaneInSession(name, '%3')],
        workingDirectory: dir.path, environment: {'PATH': '${dir.path}:${Platform.environment['PATH']}'});
    expect(r.stdout, contains(name));
    expect(File('${dir.path}/pwned').existsSync() || File('${dir.path}/pwned2').existsSync(), isFalse);
  });

  test('before pressing at a %pane the host confirms it is still in that session (a stale %N after a tmux restart)', () async {
    final dir = await Directory.systemTemp.createTemp('tmuxpane');
    addTearDown(() => dir.delete(recursive: true));
    Future<ProcessResult> check(String sessionOfPane) async {
      File('${dir.path}/tmux').writeAsStringSync('#!/bin/sh\n[ "\$1" = display-message ] && echo $sessionOfPane\n');
      Process.runSync('chmod', ['+x', '${dir.path}/tmux']);
      return Process.run('sh', ['-c', tmuxPaneInSession('dev', '%3')], environment: {'PATH': '${dir.path}:${Platform.environment['PATH']}'});
    }

    expect((await check('dev')).exitCode, 0);
    final stale = await check('other');
    expect(stale.exitCode, isNot(0));
    expect(stale.stdout, contains('pane %3 is no longer in session dev'));
  });

  test('a loose answer runs that check before it types; a rig seat has no pane, so none', () async {
    final ran = <String>[];
    SshExec.debugConnect = (h) async => SshExec.fake((cmd) async {
          ran.add(cmd.replaceAll("'\\''", "'"));
          return 'POCKETRIG_SENT\n';
        });
    await answerLooseAgent(host, agent(), allow: true);
    expect(ran.last, contains("tmux display-message -p -t '%3' '#{session_name}'"));
    expect(ran.last.indexOf('display-message'), lessThan(ran.last.indexOf('send-keys')));
    await answerLooseAgent(host, agent(pane: null), allow: true);
    expect(ran.last, isNot(contains('display-message')));
  });

  test('a two-line message goes in as one bracketed paste in a buffer of its own, then Enter; one line stays send-keys -l', () {
    final cmd = tmuxPressCommand('dev', [const TypedAnswer('one\ntwo')], pane: '%3');
    final m = RegExp(r"^printf %s 'one\ntwo' \| tmux load-buffer -b (pocketrig-send-[A-Za-z0-9_-]{12}) - && "
            r"\{ tmux paste-buffer -p -d -b (\S+) -t '%3' \|\| \{ tmux delete-buffer -b (\S+) 2>/dev/null; false; \}; \} "
            r"&& sleep 0.3 && tmux send-keys -t '%3' Enter$")
        .firstMatch(cmd);
    expect(m, isNotNull, reason: cmd);
    expect({m!.group(1), m.group(2), m.group(3)}, hasLength(1), reason: 'load, paste and delete use the same buffer');
    expect(tmuxPressCommand('dev', [const TypedAnswer('one')]), startsWith("tmux send-keys -t '=dev:' -l -- 'one'"));
    expect(tmuxPressCommand('dev', [const TypedAnswer("it's\nme")]), contains("printf %s 'it'\\''s\nme'"), reason: 'quotes survive');
  });

  test('two sends at once never share a buffer name', () {
    final names = {
      for (var i = 0; i < 50; i++)
        RegExp(r'-b (pocketrig-send-\S+) -').firstMatch(tmuxPressCommand('dev', [const TypedAnswer('a\nb')]))!.group(1)
    };
    expect(names, hasLength(50));
  });

  group('when the keys may have been typed but the marker never came back, the send is not retried by itself', () {
    Future<Object?> send(Future<String> Function(String cmd) run) async {
      SshExec.debugConnect = (h) async => SshExec.fake(run);
      try {
        await answerLooseAgent(host, agent(), allow: true);
        return null;
      } catch (e) {
        return e;
      }
    }

    test('the session check passed (READY) and no SENT: maybeSent', () async {
      final e = await send((cmd) async => 'POCKETRIG_READY\n');
      expect(e, isA<OpenRigException>().having((x) => x.maybeSent, 'maybeSent', isTrue));
    });

    test('the channel never opened: nothing ran, so the error stands and a retry is safe (not maybeSent)', () async {
      SshExec.debugConnect = (h) async => SshExec.fake((cmd) async => throw StateError('channel open failed'), neverOpens: true);
      Object? e;
      try {
        await answerLooseAgent(host, agent(), allow: true);
      } catch (x) {
        e = x;
      }
      expect(e, isA<StateError>(), reason: 'passed through, not wrapped as maybeSent');
    });

    test('the connection drops while the script runs: maybeSent', () async {
      final e = await send((cmd) async => throw StateError('socket closed'));
      expect(e, isA<OpenRigException>().having((x) => x.maybeSent, 'maybeSent', isTrue));
    });

    test('the session was not found: nothing was typed, so a retry is safe (not maybeSent)', () async {
      final e = await send((cmd) async => "can't find session: dev\n(sessions here: dev2 )");
      expect(e, isA<OpenRigException>().having((x) => x.maybeSent, 'maybeSent', isFalse));
    });

    test('confirmed: no error', () async {
      expect(await send((cmd) async => 'POCKETRIG_READY\nPOCKETRIG_SENT\n'), isNull);
    });
  });
}
