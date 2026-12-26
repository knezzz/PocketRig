// ignore_for_file: invalid_use_of_visible_for_testing_member
// Checks of the shared SSH connections that need a real sshd and tmux: `BENCH_FILE=ssh_check.dart tool/ssh_bench/run.sh`, and
// again with BENCH_MAX_SESSIONS=2 for a server that allows few channels.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/chat/session_log.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ssh/host_worker.dart';
import 'package:pocket_rig/terminal/terminal_link.dart';
import 'package:pocket_rig/terminal/transport.dart';
import 'package:xterm/xterm.dart';

final env = Platform.environment;
final dir = env['BENCH_DIR']!;
final port = int.parse(env['BENCH_PORT']!), control = int.parse(env['BENCH_CONTROL']!);

Future<void> ctl(String path) async {
  final c = HttpClient()..findProxy = (_) => 'DIRECT';
  await (await (await c.get('127.0.0.1', control, path)).close()).drain<void>();
  c.close();
}

var _n = 0;
Host host() => Host(
    id: 'c${_n++}', name: 'bench', address: '127.0.0.1', sshPort: port, sshUser: 'root', privateKeyPem: File('$dir/id').readAsStringSync());

Future<void> until(FutureOr<bool> Function() ok, String what) async {
  for (var i = 0; i < 300; i++) {
    if (await ok()) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  fail('never: $what');
}

/// `[t]ail`: not the grep's own line.
int tails(String path) => (Process.runSync('sh', ['-c', 'ps ax -o command | grep -c "[t]ail -c .*$path"']).stdout as String).trim() == '0'
    ? 0
    : 1;
int clients(String session) => (Process.runSync('tmux', ['list-clients', '-t', '=$session'], environment: {'TMUX_TMPDIR': dir}).stdout as String)
    .split('\n')
    .where((l) => l.isNotEmpty)
    .length;

Future<(TerminalLink, Terminal, List<String>)> open(Host h, int i) async {
  final t = Terminal(maxLines: 100)..resize(100, 30);
  final said = <String>[];
  final link = await connectTerminal(h, SeatTarget('rig', Seat(rigId: 'r', logicalId: 'a', sessionName: 'bench$i', runtime: 'claude-code')), t,
      onInput: (_) {}, alive: () => true, onError: said.add, onLost: () => said.add('LOST'));
  await until(() => t.buffer.getText().contains('READY'), 'pane $i drawn; $said');
  return (link!, t, said);
}

void main() {
  HttpOverrides.global = null;

  test('six terminals open at once whatever the server allows per connection, and closing one detaches tmux', () async {
    final h = host();
    final all = await Future.wait([for (var i = 1; i <= 6; i++) open(h, i)]);
    for (var i = 1; i <= 6; i++) {
      expect(clients('bench$i'), 1);
    }
    await all.first.$1.close();
    await until(() => clients('bench1') == 0, 'bench1 detached');
    expect(clients('bench2'), 1, reason: 'the others on that connection stay');
    for (final (l, _, _) in all.skip(1)) {
      await l.close();
    }
    await until(() => clients('bench6') == 0, 'bench6 detached');
  });

  test('a session that ends says Session closed; a connection that drops says lost', () async {
    final h = host();
    final (a, _, saidA) = await open(h, 7);
    final (b, _, saidB) = await open(h, 8);
    Process.runSync('tmux', ['kill-session', '-t', '=bench7'], environment: {'TMUX_TMPDIR': dir});
    await until(() => saidA.isNotEmpty, 'a ended');
    expect(saidA, ['Session closed']);
    await ctl('/cut');
    await until(() => saidB.isNotEmpty, 'b lost');
    expect(saidB, ['LOST']);
    await a.close();
    await b.close();
    final (c, _, _) = await open(h, 8); // and it opens again
    await c.close();
  });

  test('a closed chat leaves no tail on the host, while another on the same connection goes on', () async {
    final h = host();
    final got = <String>[];
    final one = SessionLogTail(h, '$dir/chat1.jsonl'), two = SessionLogTail(h, '$dir/chat2.jsonl');
    two.lines.listen(got.add);
    await one.start();
    await two.start();
    await until(() => one.caughtUp && two.caughtUp && tails('chat1.jsonl') == 1 && tails('chat2.jsonl') == 1, 'both follow');
    await one.close();
    await until(() => tails('chat1.jsonl') == 0, 'tail 1 gone');
    File('$dir/chat2.jsonl').writeAsStringSync('{"n":"after"}\n', mode: FileMode.append);
    await until(() => got.isNotEmpty && got.last == '{"n":"after"}', 'two still follows');
    await two.close();
    await until(() => tails('chat2.jsonl') == 0, 'tail 2 gone');
  });

  test('a cut connection: the log goes on with every line once, those written meanwhile too', () async {
    final h = host();
    final path = '$dir/lines.jsonl';
    final f = File(path)..writeAsStringSync([for (var i = 0; i < 500; i++) 'line $i é\n'].join());
    final got = <String>[];
    final tail = SessionLogTail(h, path);
    tail.lines.listen(got.add);
    await tail.start();
    await until(() => got.length == 500, 'history');
    for (var round = 0; round < 2; round++) {
      await ctl('/cut');
      f.writeAsStringSync('gap $round\n', mode: FileMode.append);
      await until(() => got.last == 'gap $round', 'gap $round');
    }
    expect(got, [for (var i = 0; i < 500; i++) 'line $i é', 'gap 0', 'gap 1']);
    // Rewritten shorter while away: it starts over.
    var rewound = 0;
    tail.onRewound = () => rewound++;
    await ctl('/cut');
    f.writeAsStringSync('new\n');
    await until(() => got.last == 'new', 'the new log');
    expect(rewound, 1);
    await tail.close();
  }, timeout: const Timeout(Duration(minutes: 2))); // drops this close together wait longer each time

  test('a log that does not exist yet is waited for; only the end of a long one is read', () async {
    final h = host();
    final later = File('$dir/later.jsonl');
    final got = <String>[];
    final tail = SessionLogTail(h, later.path)..lines.listen(got.add);
    await tail.start();
    await until(() => tail.caughtUp, 'live');
    later.writeAsStringSync('first\n');
    await until(() => got.isNotEmpty, 'its first line');
    expect(got, ['first']);
    await tail.close();

    final long = File('$dir/long.jsonl')..writeAsStringSync([for (var i = 0; i < 1000; i++) 'row $i\n'].join());
    final rows = <String>[];
    final end = SessionLogTail(h, long.path, historyBytes: 100)..lines.listen(rows.add);
    await end.start();
    await until(() => rows.isNotEmpty && rows.last == 'row 999', 'the end');
    expect(end.truncated, isTrue);
    expect(rows.length, inInclusiveRange(10, 12));
    await end.close();
  });

  test('run: plain and compressed give the same bytes, and an error in one task leaves the worker up', () async {
    final h = host();
    final w = HostWorker.of(h);
    final want = File('$dir/chat3.jsonl').readAsBytesSync();
    expect(await w.run('cat "$dir/chat3.jsonl"'), want);
    expect(await w.run('cat "$dir/chat3.jsonl"', zip: true), want);
    expect(await w.run('true', zip: true), isEmpty);
    expect(HostWorker.of(h), same(w));
  });
}
