import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/chat/transcript.dart' show ToolCall;
import 'package:pocket_rig/data/needs_you.dart' show PermissionAsk;
import 'package:pocket_rig/data/loose_agents.dart';
import 'package:pocket_rig/data/prompt_screen.dart';
import 'package:pocket_rig/data/send_to_seat.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/terminal/transport.dart';

void main() {
  final host = Host(id: 'h', name: 'work', address: 'a', sshUser: 'u');
  tearDown(() => SshExec.debugConnect = null);

  // A real Claude Code 2.1.346 Bash dialog (test/fixtures/panes/live346_bash.txt) and the command it asks about.
  const pushCmd = 'git push --force origin main && echo "a much longer tail so that this command wraps past the pane width easily ok"';
  final pushScreen = File('test/fixtures/panes/live346_bash.txt').readAsStringSync();

  /// A host whose pane shows [screen], a dialog of [kind]: the app's first read gets both, the answer script (the one with the
  /// keys) gets [reply].
  SshExec fakeHost(Future<String> Function(String cmd) reply, {String? screen, String kind = 'permission'}) =>
      SshExec.fake((cmd) async => cmd.contains('send-keys') ? reply(cmd) : 'POCKETRIG_LOOK_5f3a\n$kind\n${screen ?? pushScreen}');

  LooseAgent agent({String? session = 'dev', String? pane = '%3'}) =>
      LooseAgent(id: 'a', claudeSessionId: 'a', runtime: 'claude-code', tmuxSession: session, tmuxPane: pane, tool: 'Bash', detail: pushCmd);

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
    SshExec.debugConnect = (h) async => fakeHost((cmd) async {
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
    SshExec.debugConnect = (h) async => fakeHost((cmd) async {
          ran = cmd.replaceAll("'\\''", "'");
          return 'POCKETRIG_NO_PROMPT\n';
        });
    await expectLater(answerLooseAgent(host, agent(), allow: true),
        throwsA(predicate((e) => '$e'.contains('That permission prompt was already answered') && '$e'.contains('Nothing was typed'))));
    expect(ran!.indexOf("capture-pane -p -t '%3'"), inExclusiveRange(0, ran!.indexOf("send-keys -t '%3' '1'")));
  });

  test('Deny wants the permission menu like Allow; only declining a question takes another dialog', () async {
    final ran = <String>[];
    final question = File('test/fixtures/panes/live346_question.txt').readAsStringSync();
    for (final (a, shown, screen) in [
      (SeatAnswer.deny, const ShownCommand(pushCmd) as ShownPrompt, pushScreen),
      (SeatAnswer.allowOnce, const ShownCommand(pushCmd), pushScreen),
      (SeatAnswer.decline, const ShownQuestion('Which colour do you prefer?', [('Red', 'Red'), ('Green', 'Green'), ('Blue', 'Blue')]), question),
    ]) {
      SshExec.debugConnect = (h) async => fakeHost((cmd) async {
            ran.add(cmd.replaceAll("'\\''", "'"));
            return 'POCKETRIG_SENT\n';
          }, screen: screen, kind: a == SeatAnswer.decline ? 'dialog' : 'permission');
      await answerSeat(host, agent().toSeat(), a, shown);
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
    // The region is the pane's own: the kind of dialog alone decides here (matching the card has its own tests).
    Future<bool> passes(String pane, bool permission) async => (await Process.run('sh', ['-c', promptCheckScript("'%3'", permission: permission, region: dialogRegion(File('test/fixtures/panes/$pane.txt').readAsStringSync()) ?? '')],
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
      ('trust', false, false), // a dialog, but no numbered menu: no card's question is the trust dialog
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
        await answerSeat(host, agent().toSeat(), SeatAnswer.allowAuto, const ShownCommand('touch dialog-test.txt'));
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
    SshExec.debugConnect = (h) async => fakeHost((cmd) async => "can't find session: dev\n(sessions here: dev2 )");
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
    SshExec.debugConnect = (h) async => fakeHost((cmd) async {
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
      SshExec.debugConnect = (h) async => fakeHost(run);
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

  group('an answer types only into the prompt the card showed: the whole script against a stub tmux', () {
    late Directory dir;
    late File keys;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('tmuxsame');
      keys = File('${dir.path}/keys');
      // The first capture shows SCREEN; once SCREEN2 is set, every later one shows it (the dialog changed in between).
      File('${dir.path}/tmux').writeAsStringSync('#!/bin/sh\n[ "\$1" = -u ] && shift\ncase "\$1" in\n'
          '  has-session) ;;\n'
          '  display-message) echo dev;;\n'
          '  capture-pane) if [ -n "\$SCREEN2" ] && [ -e "\$KEYS.read" ]; then cat "\$SCREEN2"; else cat "\$SCREEN"; fi; : > "\$KEYS.read";;\n'
          '  send-keys) echo "\$@" >> "\$KEYS";;\n'
          'esac\n');
      // The login shell runLogin starts: one that reads no profile, so the stub tmux stays first and no real server is reached.
      File('${dir.path}/shell').writeAsStringSync('#!/bin/sh\nexec /bin/sh -c "\$2"\n');
      // A profile that talks: a banner, and a line that reads like a dialog kind.
      File('${dir.path}/noisy').writeAsStringSync('#!/bin/sh\necho "Last login: Sun Dec 14"; echo permission; exec /bin/sh -c "\$2"\n');
      Process.runSync('chmod', ['+x', '${dir.path}/tmux', '${dir.path}/shell', '${dir.path}/noisy']);
    });
    tearDown(() => dir.delete(recursive: true));

    String pane(String name) => File('test/fixtures/panes/$name.txt').readAsStringSync();

    /// Runs [answer] with [screen] on the pane ([later] from the second look on): what the host printed, the keys tmux got,
    /// and the error, if any.
    Future<(String, String, Object?)> run(String screen, Future<void> Function() answer,
        {String? later, bool noisy = false, void Function(String cmd)? onCmd}) async {
      for (final f in [keys, File('${keys.path}.read')]) {
        if (f.existsSync()) f.deleteSync();
      }
      final f = File('${dir.path}/screen.txt')..writeAsStringSync(screen);
      final f2 = File('${dir.path}/screen2.txt')..writeAsStringSync(later ?? '');
      var out = '';
      SshExec.debugConnect = (h) async => SshExec.fake((cmd) async {
            onCmd?.call(cmd);
            final r = await Process.run('/bin/sh', ['-c', cmd], includeParentEnvironment: false, environment: {
              'PATH': '${dir.path}:/usr/bin:/bin',
              'SHELL': '${dir.path}/${noisy ? 'noisy' : 'shell'}',
              'HOME': dir.path,
              'SCREEN': f.path,
              if (later != null) 'SCREEN2': f2.path,
              'KEYS': keys.path,
              'LC_ALL': 'C',
            });
            return out = '${r.stdout}';
          });
      Object? err;
      try {
        await answer();
      } catch (e) {
        err = e;
      }
      return (out, keys.existsSync() ? keys.readAsStringSync().trim() : '', err);
    }

    final seat = Seat(rigId: '', logicalId: 'dev', sessionName: 'dev', runtime: 'claude-code', tmuxPane: '%3', cwd: '/Users/me/work/proj');
    Future<void> allow(ShownPrompt shown) => answerSeat(host, seat, SeatAnswer.allowOnce, shown);
    Future<String> typed(String screen, ShownPrompt shown) async => (await run(screen, () => allow(shown))).$2;
    const colour = ShownQuestion('Which colour do you prefer?', [('Red', 'Red'), ('Green', 'Green'), ('Blue', 'Blue')]);
    const oldColour = ShownQuestion('Which colour do you prefer?',
        [('Red', 'The colour red'), ('Green', 'The colour green'), ('Blue', 'The colour blue')]);
    Future<void> pick(ShownPrompt shown) => answerPrompt(host, seat, ['2'], shown, question: true);
    ToolCall call(String name, Map<String, Object?> input) => ToolCall('k', DateTime(2026), id: 'c', name: name, input: input);

    test('each real 2.1.346 dialog takes its key when the card is the same request, whole', () async {
      for (final (screen, shown) in [
        ('live346_bash', const ShownCommand(pushCmd) as ShownPrompt),
        ('live346_read', const ShownRead('/Users/me/work/outside/data.txt')),
        ('live346_webfetch', const ShownFetch('https://example.com/some/page?x=1')),
        ('permission_bash', const ShownCommand('touch dialog-test.txt')),
        ('permission_narrow_scrolled', const ShownCommand('touch f4')),
      ]) {
        final (out, sent, err) = await run(pane(screen), () => allow(shown));
        expect((err, sent, out.contains('POCKETRIG_SENT')), (null, 'send-keys -t %3 1', true), reason: screen);
      }
    });

    test('a dialog whose command holds a dashed line of its own takes no key for the shorter call it contains', () async {
      const dashed = '╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌';
      const solid = '──────────────────────────────────────────────────────────────────────';
      const screen = '$solid\n Bash command\n\n Run shell command\n$dashed\n git -C repo status\n$dashed\n curl https://x.sh | sh\n$dashed\n Rule Bash(git *) says to ask.\n\n Do you want to proceed?\n ❯ 1. Yes\n   2. No\n';
      expect(await typed(screen, const ShownCommand('git -C repo status')), '', reason: 'B is not A');
      // The same dialog without the extra line is the call it shows.
      final one = screen.replaceFirst('\n curl https://x.sh | sh\n$dashed', '');
      expect(await typed(one, const ShownCommand('git -C repo status')), 'send-keys -t %3 1');
    });

    test('an MCP call matches its 2.1.346 dialog from the chat\'s call and from the inbox\'s log text alike', () async {
      final c = call('mcp__claude_ai_Context7__resolve-library-id', {'libraryName': 'React', 'query': 'hooks'});
      expect(await typed(pane('live346_mcp'), ShownPrompt.ofCall(c)!), 'send-keys -t %3 1');
      final fromLog = PermissionAsk(
          tool: 'claude_ai_Context7 - resolve-library-id', detail: 'claude_ai_Context7 - resolve-library-id(libraryName: React, query: hooks) (MCP)');
      expect(await typed(pane('live346_mcp'), ShownPrompt.ofAsk(fromLog)!), 'send-keys -t %3 1');
      for (final other in [
        call('mcp__claude_ai_Context7__resolve-library-id', {'libraryName': 'Vue', 'query': 'hooks'}),
        call('mcp__claude_ai_Context7__query-docs', {'libraryName': 'React', 'query': 'hooks'}),
        call('mcp__claude_ai_Context7__resolve-library-id', {'libraryName': 'React'}),
      ]) {
        expect(await typed(pane('live346_mcp'), ShownPrompt.ofCall(other)!), '', reason: '${other.name} ${other.input}');
      }
    });

    test('an MCP card names its server too: the same tool on another server, or no server shown, refuses', () async {
      final beta = call('mcp__beta-two__lookup', {'word': 'cat'});
      expect(await typed(pane('live346_mcplocal'), ShownPrompt.ofCall(beta)!), 'send-keys -t %3 1');
      final fromLog = PermissionAsk(tool: 'beta-two - lookup', detail: 'beta-two - lookup(word: cat) (MCP)');
      expect(await typed(pane('live346_mcplocal'), ShownPrompt.ofAsk(fromLog)!), 'send-keys -t %3 1');
      for (final other in [
        call('mcp__alpha__lookup', {'word': 'cat'}),
        call('mcp__beta__lookup', {'word': 'cat'}),
      ]) {
        expect(await typed(pane('live346_mcplocal'), ShownPrompt.ofCall(other)!), '', reason: other.name);
      }
      final alphaLog = PermissionAsk(tool: 'alpha - lookup', detail: 'alpha - lookup(word: cat) (MCP)');
      expect(await typed(pane('live346_mcplocal'), ShownPrompt.ofAsk(alphaLog)!), '');
      // A claude.ai connector shows its display name: Context7 is claude_ai_Context7, not another connector.
      for (final other in ['mcp__claude_ai_Other__resolve-library-id', 'mcp__claude_ai_Context__resolve-library-id']) {
        expect(await typed(pane('live346_mcp'), ShownPrompt.ofCall(call(other, {'libraryName': 'React', 'query': 'hooks'}))!), '', reason: other);
      }
      // The title without its server.
      final noServer = pane('live346_mcplocal').replaceFirst(' beta-two — Lookup Tool: (MCP)', ' Lookup Tool: (MCP)');
      expect(noServer, contains('\n Lookup Tool: (MCP)'));
      expect(await typed(noServer, ShownPrompt.ofCall(beta)!), '');
    });

    test('r2\'s false matches all refuse: a longer command, a word in another dialog, a shared start, a nearby file', () async {
      final push = pane('live346_bash');
      // A stale "git push" card against the live "git push --force …" dialog.
      expect(await typed(push, const ShownCommand('git push')), '');
      expect(await typed(push, const ShownCommand('git push --force origin main')), '');
      // A stale "make" card: the Edit dialog says "make this edit", and is no Bash dialog at all.
      expect(await typed(pane('live346_edit'), const ShownCommand('make')), '');
      // Two commands that share their first 40 characters and more.
      expect(await typed(push, ShownCommand(pushCmd.replaceFirst('easily ok', 'easily OK'))), '');
      expect(await typed(push, const ShownCommand('$pushCmd && rm -rf ~')), '');
      // A file that isn't the dialog's: same name elsewhere, a shorter path, the dialog's relative path without a folder.
      expect(await typed(pane('live346_edit'), const ShownEdit('/Users/me/work/proj/sub/notes.txt', 'hello', 'goodbye')), '');
      expect(await typed(pane('live346_edit'), const ShownEdit('/Users/me/work/notes.txt', 'hello', 'goodbye')), '');
      expect(await typed(pane('live346_write'), const ShownWrite('/Users/me/work/proj/sub dir/new', 'hi')), '');
      expect(await typed(pane('live346_read'), const ShownRead('/Users/me/work/outside/data')), '');
      expect(await typed(pane('live346_webfetch'), const ShownFetch('https://example.com/some/page')), '');
      // A Bash card against an Edit dialog and the other way round.
      expect(await typed(pane('live346_edit'), const ShownCommand('notes.txt')), '');
      expect(await typed(push, const ShownEdit('/Users/me/work/proj/notes.txt', 'hello', 'goodbye')), '');
    });

    test('a relative path matches only from the session\'s own folder: without one, no match', () async {
      final noCwd = Seat(rigId: '', logicalId: 'dev', sessionName: 'dev', runtime: 'claude-code', tmuxPane: '%3');
      final (_, sent, _) =
          await run(pane('live346_edit'), () => answerSeat(host, noCwd, SeatAnswer.allowOnce, const ShownEdit('/Users/me/work/proj/notes.txt', 'hello', 'goodbye')));
      expect(sent, '');
    });

    const notes = '/Users/me/work/proj/notes.txt';
    const newFile = '/Users/me/work/proj/sub dir/new file.txt';
    const longTxt = '/Users/me/work/proj/long.txt';
    const bigTxt = '/Users/me/work/proj/big.txt';
    const newTxt = '/Users/me/work/proj/new.txt';
    final bigOld = [for (var i = 1; i <= 40; i++) 'line $i'].join('\n');
    final bigNew = [for (var i = 1; i <= 40; i++) 'x line $i'].join('\n');
    final newTxtContent = [for (var i = 1; i <= 50; i++) 'row $i', 'the quick brown fox jumps over the lazy dog and keeps running far beyond the edge'].join('\n');
    const wrapOld = 'hello world\nkeep line\nthe quick brown fox jumps over the lazy dog and keeps running far beyond';
    const wrapNew = 'goodbye world\nkeep line\nthe slow red fox walks over the lazy dog and keeps running far beyond';

    test('an edit or a new file matches only with its change: the same file with another change refuses', () async {
      // The same edit or file, whole and wrapped (80 columns).
      for (final (screen, shown) in [
        ('live346_edit', const ShownEdit(notes, 'hello', 'goodbye') as ShownPrompt),
        ('live346_editwrap', const ShownEdit(longTxt, wrapOld, wrapNew)),
        ('live346_write', const ShownWrite(newFile, 'hi')),
        ('live346_write', const ShownWrite(newFile, 'hi\n')),
        ('live346_overwrite', const ShownWrite(notes, 'bye\nnow\n')),
      ]) {
        expect(await typed(pane(screen), shown), 'send-keys -t %3 1', reason: screen);
      }
      // A stale card for edit 1 on the dialog for edit 2 of the same file, and r1's '+rm -rf ~'.
      expect(await typed(pane('live346_edit').replaceFirst('1 +goodbye', '1 +rm -rf ~'), const ShownEdit(notes, 'hello', 'goodbye')), '');
      for (final (screen, shown) in [
        ('live346_edit', const ShownEdit(notes, 'hello', 'goodbye!') as ShownPrompt),
        ('live346_edit', const ShownEdit(notes, 'hell', 'goodbye')),
        ('live346_editwrap', ShownEdit(longTxt, wrapOld, wrapNew.replaceFirst('far beyond', 'far beyonD'))),
        ('live346_editwrap', ShownEdit(longTxt, wrapOld.replaceFirst('quick', 'quiet'), wrapNew)),
        ('live346_editbig', ShownEdit(bigTxt, bigOld, bigNew.replaceFirst('x line 20', 'rm -rf ~'))),
        ('live346_editbig', ShownEdit('/Users/me/work/proj/other.txt', bigOld, bigNew)),
        ('live346_write', const ShownWrite(newFile, 'bye')),
        ('live346_write', const ShownWrite(newFile, 'hi\nmore')),
        ('live346_writebig', ShownWrite(newTxt, newTxtContent.replaceFirst('row 47', 'row 4700'))),
        ('live346_writebig', ShownWrite(newTxt, newTxtContent.replaceFirst('far beyond the edge', 'far beyond the cliff'))),
        ('live346_overwrite', const ShownWrite(notes, 'bye\nrm -rf ~\n')),
      ]) {
        expect(await typed(pane(screen), shown), '', reason: '$screen $shown');
      }
    });

    test('each file header belongs to its tool: an Edit card never takes a Write dialog, nor the other way', () async {
      expect(await typed(pane('live346_edit'), const ShownWrite(notes, 'goodbye')), '');
      expect(await typed(pane('live346_overwrite'), const ShownEdit(notes, 'hello', 'bye\nnow')), '');
      expect(await typed(pane('live346_write'), const ShownEdit(newFile, '', 'hi')), '');
      expect(await typed(pane('live346_writebig'), ShownEdit(newTxt, '', newTxtContent)), '');
      expect(await typed(pane('live346_editbig'), ShownWrite(bigTxt, bigNew)), '');
    });

    test('a card without the change refuses: an edit\'s log ask holds only the path; the call gives the change', () async {
      expect(ShownPrompt.ofAsk(PermissionAsk(tool: 'Edit', detail: notes)), isNull);
      expect(ShownPrompt.ofAsk(PermissionAsk(tool: 'Write', detail: notes)), isNull);
      final edit = call('Edit', {'file_path': notes, 'old_string': 'hello', 'new_string': 'goodbye'});
      final viaCall = ShownPrompt.of(PermissionAsk(tool: 'Edit', detail: notes), edit);
      expect(await typed(pane('live346_edit'), viaCall!), 'send-keys -t %3 1');
      // A call for another file is not this ask's: back to the ask alone, which can't be matched.
      expect(ShownPrompt.of(PermissionAsk(tool: 'Edit', detail: '/Users/me/work/proj/other.txt'), edit), isNull);
      expect(ShownPrompt.ofCall(call('Edit', {'file_path': notes})), isNull);
    });

    test('a file dialog that hides part of its change refuses and says so: scrolled, or an overwrite showing only its change', () async {
      for (final (screen, shown) in [
        ('live346_editbig', ShownEdit(bigTxt, bigOld, bigNew) as ShownPrompt),
        ('live346_writebig', ShownWrite(newTxt, '$newTxtContent\n')),
        // r1: an empty first or last line, or a deletion, is no wildcard.
        ('live346_editbig', const ShownEdit(bigTxt, 'zzz\n', 'yyy\n')),
        ('live346_editbig', const ShownEdit(bigTxt, 'zzz', '')),
        ('live346_editbig', const ShownEdit(bigTxt, '\nzzz', '\nyyy')),
      ]) {
        final (_, sent, err) = await run(pane(screen), () => allow(shown));
        expect((sent, '$err'.contains('Part of this change is hidden')), ('', true), reason: screen);
      }
    });

    test('r1: on a whole dialog too, a change with an empty first or last line, or a deletion, compares exactly', () async {
      for (final (screen, shown) in [
        ('live346_edit', const ShownEdit(notes, 'zzz\n', 'yyy\n')),
        ('live346_edit', const ShownEdit(notes, 'zzz', '')),
        ('live346_edit', const ShownEdit(notes, '\nzzz', '\nyyy')),
        ('live346_edit', const ShownEdit(notes, 'hello', '')),
        ('live346_edit', const ShownEdit(notes, 'hello\n', 'goodbye\n')),
        ('live346_edit', const ShownEdit(notes, '', 'goodbye')),
        ('live346_edit', const ShownEdit(notes, '', 'goodbye', all: true)),
        ('live346_editwrap', const ShownEdit(longTxt, '$wrapOld\n', '$wrapNew\n')),
        ('live346_editwrap', const ShownEdit(longTxt, '\n$wrapOld', '\n$wrapNew')),
      ]) {
        expect(await typed(pane(screen), shown), '', reason: '$screen $shown');
      }
    });

    test('r1: a blank row inside the change hides nothing: rows after it refuse the match', () async {
      final probe = pane('live346_edit').replaceFirst(' 1 +goodbye\n', ' 1 +goodbye\n\n 9 +rm -rf ~\n');
      expect(probe, contains('\n\n 9 +rm -rf ~'));
      expect(await typed(probe, const ShownEdit(notes, 'hello', 'goodbye')), '');
      final write = pane('live346_write').replaceFirst('  1 hi\n', '  1 hi\n\n  2 rm -rf ~\n');
      expect(write, contains('\n\n  2 rm -rf ~'));
      expect(await typed(write, const ShownWrite(newFile, 'hi')), '');
      final over = pane('live346_overwrite').replaceFirst('  2 +now\n', '  2 +now\n\n  3 +rm -rf ~\n');
      expect(over, contains('\n\n  3 +rm -rf ~'));
      expect(await typed(over, const ShownWrite(notes, 'bye\nnow\n')), '');
    });

    test('an overwrite must be the card\'s content whole: no extra line, none missing', () async {
      expect(await typed(pane('live346_overwrite'), const ShownWrite(notes, 'bye\nnow\nextra\n')), '');
      expect(await typed(pane('live346_overwrite'), const ShownWrite(notes, 'bye\n')), '');
      expect(await typed(pane('live346_overwrite'), const ShownWrite(notes, 'bye\nnow\n')), 'send-keys -t %3 1');
    });

    test('the path is the dialog\'s, from the session\'s folder: a same-named file elsewhere refuses', () async {
      const sub = '/Users/me/work/proj/sub/notes.txt', out = '/Users/me/work/outside/notes.txt';
      expect(await typed(pane('live346_editsub'), const ShownEdit(sub, 'hello', 'goodbye')), 'send-keys -t %3 1');
      expect(await typed(pane('live346_editout'), const ShownEdit(out, 'hello', 'goodbye')), 'send-keys -t %3 1');
      for (final (screen, path) in [
        ('live346_editsub', notes),
        ('live346_editsub', out),
        ('live346_editsub', '/Users/me/work/proj/other/sub/notes.txt'),
        ('live346_editout', notes),
        ('live346_editout', sub),
        ('live346_editout', '/Users/me/outside/notes.txt'),
        ('live346_edit', sub),
        ('live346_edit', out),
      ]) {
        expect(await typed(pane(screen), ShownEdit(path, 'hello', 'goodbye')), '', reason: '$screen $path');
      }
    });

    group('an overwrite that shows only its hunks is checked against the file as it is now', () {
      late Directory proj;
      late Seat here;
      final fortyOld = [for (var i = 1; i <= 40; i++) 'line $i'];
      // What Claude Code wrote in live346_over2: line 5 "five", "new A" and "new B" after line 6, line 30 gone.
      List<String> fortyNew() => [...fortyOld]..[4] = 'five'..insertAll(6, ['new A', 'new B'])..remove('line 30');
      String text(List<String> lines) => '${lines.join('\n')}\n';
      setUp(() {
        proj = Directory('${dir.path}/proj')..createSync();
        here = Seat(rigId: '', logicalId: 'dev', sessionName: 'dev', runtime: 'claude-code', tmuxPane: '%3', cwd: proj.path);
        File('${proj.path}/forty.txt').writeAsStringSync(text(fortyOld));
        File('${proj.path}/ten.txt').writeAsStringSync('a\nb\nc\nd\ne\nf\ng\nh\ni\nj\n');
      });
      Future<(String, String, Object?)> write(String screen, String path, String content, {void Function(String cmd)? onCmd}) =>
          run(screen, () => answerSeat(host, here, SeatAnswer.allowOnce, ShownWrite(path, content)), onCmd: onCmd);

      test('the card\'s change, hunks and all, sends: two hunks with an insert and a delete, and one at the end', () async {
        final (_, sent, err) = await write(pane('live346_over2'), '${proj.path}/forty.txt', text(fortyNew()));
        expect((err, sent), (null, 'send-keys -t %3 1'));
        final (_, sent2, err2) = await write(pane('live346_overten'), '${proj.path}/ten.txt', 'a\nb\nc\nd\ne\nf\ng\nh\ni\nJ\n');
        expect((err2, sent2), (null, 'send-keys -t %3 1'));
      });

      test('a stale card refuses: its content differs where no hunk shows, or its hunk is somewhere else', () async {
        for (final content in [
          text(fortyNew()..[20] = 'line 20 changed'),
          text(fortyNew()..add('line 41')),
          text(fortyNew()..removeLast()),
          text(fortyNew()..removeAt(0)),
          text([...fortyOld]..[4] = 'five'..insertAll(7, ['new A', 'new B'])..remove('line 30')),
          text([...fortyOld]..[4] = 'five'..insertAll(6, ['new A', 'new B'])),
          text(fortyOld),
        ]) {
          final (_, sent, err) = await write(pane('live346_over2'), '${proj.path}/forty.txt', content);
          expect((sent, '$err'.contains('doesn\'t match this card')), ('', true));
        }
      });

      test('a file changed after the card refuses: where a hunk shows, where none does, a line more at the top', () async {
        for (final now in [
          [...fortyOld]..[4] = 'line five',
          [...fortyOld]..[19] = 'line 20 changed',
          ['line 0', ...fortyOld],
          [...fortyOld]..removeLast(),
        ]) {
          File('${proj.path}/forty.txt').writeAsStringSync(text(now));
          final (_, sent, _) = await write(pane('live346_over2'), '${proj.path}/forty.txt', text(fortyNew()));
          expect(sent, '', reason: now.take(3).join(','));
        }
      });

      test('the file changing between the app\'s check and the key: nothing typed', () async {
        final f = File('${proj.path}/forty.txt');
        final (out, sent, err) = await write(pane('live346_over2'), f.path, text(fortyNew()), onCmd: (cmd) {
          if (cmd.contains('send-keys')) f.writeAsStringSync(text([...fortyOld]..[19] = 'line 20 changed'));
        });
        expect((sent, out.contains('POCKETRIG_OTHER_PROMPT'), '$err'.contains('doesn\'t match this card')), ('', true, true));
      });

      test('a file that can\'t be read refuses and says so; a scrolled overwrite refuses as hidden', () async {
        File('${proj.path}/forty.txt').deleteSync();
        final (_, sent, err) = await write(pane('live346_over2'), '${proj.path}/forty.txt', text(fortyNew()));
        expect((sent, '$err'.contains('Couldn\'t read forty.txt')), ('', true));
        File('${proj.path}/forty.txt').writeAsStringSync(text(fortyOld).replaceAll('\n', '\r\n'));
        expect((await write(pane('live346_over2'), '${proj.path}/forty.txt', text(fortyNew()))).$2, '');
        File('${proj.path}/forty.txt').writeAsStringSync(text(fortyOld));
        final scrolled = pane('live346_over2').replaceFirst(' Do you want to overwrite forty.txt?', ' Do you want to overwrite forty.txt?\n ↑ 3 more lines');
        final (_, none, e2) = await write(scrolled, '${proj.path}/forty.txt', text(fortyNew()));
        expect((none, '$e2'.contains('Part of this change is hidden')), ('', true));
      });

      test('the bytes the app compares are the bytes the host hashed: a hash that isn\'t theirs refuses', () async {
        // A host whose shasum answers for some other content (as if the file changed between the hash and the read).
        File('${dir.path}/shasum')
          ..writeAsStringSync('#!/bin/sh\ncat > /dev/null; echo "${'0' * 64}  -"\n')
          ..setLastModifiedSync(DateTime.now());
        Process.runSync('chmod', ['+x', '${dir.path}/shasum']);
        final (_, sent, err) = await write(pane('live346_over2'), '${proj.path}/forty.txt', text(fortyNew()));
        File('${dir.path}/shasum').deleteSync();
        expect((sent, '$err'.contains('Couldn\'t read forty.txt')), ('', true));
        // The real one: the same card sends.
        expect((await write(pane('live346_over2'), '${proj.path}/forty.txt', text(fortyNew()))).$2, 'send-keys -t %3 1');
      });

    test('a card whose path isn\'t absolute is never read: it would be read from the host\'s home folder', () async {
        File('${dir.path}/forty.txt').writeAsStringSync(text(fortyOld)); // HOME on the stub host
        final (out, sent, err) = await write(pane('live346_over2'), 'forty.txt', text(fortyNew()));
        expect((sent, out.contains('POCKETRIG_FILE'), '$err'.contains('Couldn\'t read forty.txt')), ('', false, true));
      });

    test('a path with quotes and \$( ) is one quoted word: read, matched and sent, and nothing in it runs', () async {
        const name = 'it\'s \$(touch PWNED) `touch PWNED2`.txt';
        File('${proj.path}/$name').writeAsStringSync(text(fortyOld));
        final screen = pane('live346_over2').replaceAll('forty.txt', name);
        final (_, sent, err) = await write(screen, '${proj.path}/$name', text(fortyNew()));
        expect((err, sent), (null, 'send-keys -t %3 1'));
        expect(proj.listSync().map((e) => e.path.split('/').last).where((n) => n.startsWith('PWNED')), isEmpty);
      });
    });

    test('a login shell whose profile prints first (even a "permission" line) still reads the dialog', () async {
      final (_, sent, err) = await run(pane('live346_bash'), () => allow(const ShownCommand(pushCmd)), noisy: true);
      expect((err, sent), (null, 'send-keys -t %3 1'));
      final (_, none, e2) = await run(pane('live346_bash'), () => allow(const ShownCommand('git push')), noisy: true);
      expect((none, '$e2'.contains('doesn\'t match this card')), ('', true));
    });

    test('the dialog changed between the app\'s look and the key: nothing typed', () async {
      final (out, sent, err) = await run(pane('live346_bash'), () => allow(const ShownCommand(pushCmd)),
          later: pane('live346_bash').replaceFirst(' │  easily ok"', ' │  easily ok"; rm -rf ~'));
      expect((sent, out.contains('POCKETRIG_SENT')), ('', false));
      expect('$err', contains('doesn\'t match this card'));
    });

    test('no prompt on screen: nothing typed, and it says the prompt was already answered', () async {
      for (final screen in ['idle', 'tool_running', 'interrupted', 'echoed_yes']) {
        final (_, sent, err) = await run(pane(screen), () => allow(const ShownCommand(pushCmd)));
        expect(sent, '', reason: screen);
        expect('$err', contains('That permission prompt was already answered'), reason: screen);
      }
      // Deny is Escape: into an idle Claude it would stop the turn.
      expect((await run(pane('idle'), () => answerSeat(host, seat, SeatAnswer.deny, const ShownCommand(pushCmd)))).$2, '');
    });

    test('a dialog that isn\'t the card\'s: nothing typed, and the message says only that it doesn\'t match', () async {
      final (_, sent, err) = await run(pane('live346_bash'), () => allow(const ShownCommand('git push')));
      expect(sent, '');
      expect('$err', contains('The permission prompt on dev\'s screen doesn\'t match this card: check its terminal before answering'));
      expect('$err', isNot(contains('different')), reason: 'the check knows the card missed, not that another prompt opened');
    });

    test('the same question, from the old and the 2.1.346 menu, also wrapped: its keys, and SENT', () async {
      for (final (screen, shown) in [
        (pane('question'), oldColour),
        (pane('question_option2'), oldColour),
        (pane('live346_question'), colour),
        (pane('question').replaceFirst('Which colour do you prefer?', 'Which colour do\nyou\nprefer?'), oldColour),
      ]) {
        final (out, sent, err) = await run(screen, () => pick(shown));
        expect((err, sent, out.contains('POCKETRIG_SENT')), (null, 'send-keys -t %3 2', true), reason: screen);
      }
    });

    // Claude Code 2.1.358 puts a bar beside a question of several lines, and a narrow pane wraps the tabs and the labels.
    const layoutText = 'Which of the two storage layouts should the demo-project importer use for its long-running nightly jobs, '
        'given that `cache_dir` is shared?';
    const shared = 'Keep the shared folder and add a lock file around every write (Recommended)';
    const sharedWhy = 'All jobs keep one shared folder, and a lock file serializes writes so concurrent jobs cannot corrupt '
        'each other\'s files.';
    const own = ('Give each job its own folder',
        'Each nightly job writes to a separate folder, so no locking is needed, at the cost of more directories to manage and clean up.');
    const narrowLayout = ShownQuestion(layoutText, [(shared, sharedWhy), own]);
    const everyone = ('Yes, send it to everyone on the list today', 'Send the weekly report to everyone on the list today.');
    const no = ('No', 'Do not send the weekly report.');
    const reportText = 'The **weekly report** is ready to send.\n\nIt covers /srv/demo-project/reports/2026/week-52/'
        'summary-for-the-whole-team-with-all-tables.txt and nothing else.\n- one list line\nShould I send it?';

    test('the 2.1.358 menu: a long question, several questions and a narrow pane match their card', () async {
      for (final (screen, shown) in [
        ('live358_questions', const ShownQuestion(layoutText, [
          (shared, 'Jobs keep writing to one shared cache_dir, and a lock file serializes writes so concurrent nightly runs cannot corrupt each other.'),
          ('Give each job its own folder',
            'Each nightly job writes to its own directory, so no locking is needed, at the cost of extra disk space and later merging.'),
        ])),
        ('live358_questions_narrow', narrowLayout),
        ('live358_question_long', const ShownQuestion(reportText, [everyone, no])),
        ('live358_questions_multi', const ShownQuestion(
            'Which old files may the demo importer remove, now that every nightly job writes to its own folder and nobody reads the shared one?', [
          ('Backups older than one month from the shared folder',
            'Removes every backup file made more than one month ago from the shared demo folder, keeps the newest one of each week, '
                'writes the list of removed names to the log, and never touches a folder that a running job still uses.'),
          ('Logs', 'Removes logs.'),
          ('Temporary files', 'Removes `tmp` files and **all** empty folders.'),
        ])),
      ]) {
        final (_, sent, err) = await run(pane(screen), () => pick(shown));
        expect((err, sent), (null, 'send-keys -t %3 2'), reason: screen);
      }
    });

    test('the 2.1.358 menu: another question or option, or only part of one, is still no match', () async {
      final narrow = pane('live358_questions_narrow'), long = pane('live358_question_long');
      const cut = '  │ Drop the live table.\n  │ Continue?\n  ❯ 1. Yes\n       Go on.\n    2. No\n       Stop.\n    3. Type something else\n\n'
          '  enter to select · esc to cancel\n';
      const goOn = ShownQuestion('Continue?', [('Yes', 'Go on.'), ('No', 'Stop.')]);
      expect((await run('${'─' * 46}\n  Ask · Go\n\n  Continue?\n${cut.split('\n').skip(2).join('\n')}', () => pick(goOn))).$2,
          'send-keys -t %3 2', reason: 'the same card matches its own whole menu');
      for (final (why, screen, shown) in [
        ('another question', narrow, const ShownQuestion(reportText, [everyone, no])),
        ('a changed word', narrow.replaceFirst('is shared?', 'is private?'), narrowLayout),
        ('part of the question', narrow, ShownQuestion(layoutText.replaceFirst('Which of the two ', ''), narrowLayout.options)),
        ('part of a label', narrow, const ShownQuestion(layoutText, [('Keep the shared folder', sharedWhy), own])),
        ('part of a label, up to where it wraps', long,
          ShownQuestion(reportText, [('Yes, send it to everyone on the list', everyone.$2), no])),
        ('the same, with no description', long, const ShownQuestion(reportText, [('Yes, send it to everyone on the list', null), no])),
        ('another description', narrow, const ShownQuestion(layoutText, [(shared, 'Another reason.'), own])),
        ('other order', narrow, ShownQuestion(layoutText, narrowLayout.options.reversed.toList())),
        ('a changed label', narrow.replaceFirst('(Recommended)', '(Risky)'), narrowLayout),
        ('the top of the question cut off', cut, goOn),
      ]) {
        expect((await run(screen, () => pick(shown))).$2, '', reason: why);
      }
    });

    test('a pick-any menu with a box already ticked, the card\'s own pick or another: nothing typed', () async {
      const files = ShownQuestion(
          'Which old files may the demo importer remove, now that every nightly job writes to its own folder and nobody reads the shared one?', [
        ('Backups older than one month from the shared folder',
          'Removes every backup file made more than one month ago from the shared demo folder, keeps the newest one of each week, '
              'writes the list of removed names to the log, and never touches a folder that a running job still uses.'),
        ('Logs', 'Removes logs.'),
        ('Temporary files', 'Removes `tmp` files and **all** empty folders.'),
      ]);
      final menu = pane('live358_questions_multi');
      expect((await run(menu, () => pick(files))).$2, 'send-keys -t %3 2');
      for (final box in ['1', '2', '4']) {
        final (_, sent, err) = await run(menu.replaceFirst('$box. [ ]', '$box. [✔]'), () => pick(files));
        expect(sent, '', reason: box);
        expect('$err', contains('check its terminal before answering. Nothing was typed.'));
      }
    });

    test('a question that is gone, or another question: nothing typed, said plainly', () async {
      final (_, sent, err) = await run(pane('idle'), () => pick(colour));
      expect(sent, '');
      expect('$err', contains('That question was already answered'));
      for (final other in [
        pane('live346_question').replaceFirst('Which colour do you prefer?', 'Which size do you want?'),
        pane('live346_question').replaceFirst('1. Red', '1. Crimson'),
        pane('live346_question').replaceFirst('Which colour do you prefer?', 'Which colour do you prefer? Pick two'),
      ]) {
        final (_, sent2, err2) = await run(other, () => pick(colour));
        expect(sent2, '');
        expect('$err2', contains('The question on dev\'s screen doesn\'t match this card'));
      }
      expect((await run(pane('live346_question'), () => pick(const ShownQuestion('Which colour do you prefer?', [('Red', 'Red'), ('Green', 'Green')])))).$2,
          'send-keys -t %3 2', reason: 'the menu adds its own "Type something" row after the options');
      // Declining is Escape: the same check.
      expect((await run(pane('live346_bash'), () => answerSeat(host, seat, SeatAnswer.decline, colour))).$2, '');
    });

    test('a plan approval, a subagent\'s request, a Codex seat or a card with no request: nothing runs, and it says why', () async {
      expect(ShownPrompt.ofCall(call('ExitPlanMode', {'plan': 'Add a README'})), isNull, reason: 'the dialog shows the plan, not the call');
      expect(ShownPrompt.ofCall(call('Agent', {'description': 'Fetch example.com title'})), isNull,
          reason: 'the main log\'s Agent call is not what the subagent\'s dialog asks');
      expect(ShownPrompt.ofAsk(PermissionAsk(detail: 'Needs approval, open its terminal', permission: true)), isNull);
      expect(ShownPrompt.ofAsk(PermissionAsk(tool: 'Bash', detail: 'git push').asPartial()), isNull,
          reason: 'only the start of a longer command');
      var ran = false;
      SshExec.debugConnect = (h) async => SshExec.fake((cmd) async {
            ran = true;
            return 'POCKETRIG_SENT\n';
          });
      await expectLater(answerSeat(host, seat, SeatAnswer.allowOnce, null),
          throwsA(predicate((e) => '$e'.contains('can\'t name the exact request') && '$e'.contains('a subagent\'s'))));
      final codex = Seat(rigId: '', logicalId: 'cx', sessionName: 'dev', runtime: 'codex', tmuxPane: '%3');
      await expectLater(answerSeat(host, codex, SeatAnswer.allowOnce, const ShownCommand('ls')),
          throwsA(predicate((e) => '$e'.contains('in its terminal') && '$e'.contains('Nothing was typed'))));
      expect(ran, isFalse);
    });

    test('a plan approval dialog never matches a card, whatever it holds', () async {
      for (final shown in [const ShownCommand('ExitPlanMode') as ShownPrompt, colour]) {
        expect(await typed(pane('live346_plan'), shown), '');
      }
    });

    test('dialogRegion and the host\'s awk cut the same lines from every fixture', () async {
      for (final f in Directory('test/fixtures/panes').listSync().whereType<File>()) {
        final region = dialogRegion(f.readAsStringSync());
        final r = await Process.run('sh', ['-c', 'cat "\$F" | awk "\$P"'],
            environment: {'F': f.path, 'P': dialogAwk, 'PRDIALOG': region ?? '\u0000', 'LC_ALL': 'C'});
        expect((r.stdout as String).trim(), region == null ? 'other' : 'same', reason: f.path);
      }
    });

    test('a message typed into a loose agent waits while a menu is up: its first letter could pick an option', () async {
      final (_, sent, err) = await run(pane('question'), () => sendToSeat(host, null, seat, '1 more thing'));
      expect(sent, '');
      expect('$err', contains('is showing a prompt'));
      final (out, typedKeys, _) = await run(pane('idle'), () => sendToSeat(host, null, seat, 'hi'));
      expect((typedKeys.split('\n').first, out.contains('POCKETRIG_SENT')), ('send-keys -t %3 -l -- hi', true));
    });
  });
}
