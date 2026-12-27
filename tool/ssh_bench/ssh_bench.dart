// ignore_for_file: invalid_use_of_visible_for_testing_member
// Measures the app's own SSH code against a real sshd behind a latency proxy. Run by run.sh; prints one `RESULT name json`
// line per measurement. Only what both sides of a comparison have is used, so it also runs in an older checkout.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/chat/session_log.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/terminal/terminal_link.dart';
import 'package:pocket_rig/terminal/transport.dart';
import 'package:xterm/xterm.dart';

final env = Platform.environment;
final dir = env['BENCH_DIR']!;
final port = int.parse(env['BENCH_PORT']!), control = int.parse(env['BENCH_CONTROL']!);
final only = env['BENCH_ONLY']?.split(',');

Future<Map<String, dynamic>> ctl(String path) async {
  final c = HttpClient()..findProxy = (_) => 'DIRECT';
  final r = await (await c.get('127.0.0.1', control, path)).close();
  final body = await r.transform(utf8.decoder).join();
  c.close();
  return jsonDecode(body) as Map<String, dynamic>;
}

var _n = 0;
Host host({bool locked = false, String? lan, String address = '127.0.0.1'}) => Host(
      id: 'b${_n++}', // never a connection left by the last measurement
      name: 'bench',
      address: address,
      lanAddress: lan,
      sshPort: port,
      sshUser: 'root',
      privateKeyPem: File('$dir/${locked ? 'idp' : 'id'}').readAsStringSync(),
      keyPassphrase: locked ? 'pass phrase' : null,
    );

void report(String name, Object value) => stdout.writeln('RESULT $name ${jsonEncode(value)}');
double median(List<int> v) => ((v..sort())[v.length ~/ 2] + v[(v.length - 1) ~/ 2]) / 2;

Seat seat(int i) => Seat(rigId: 'r', logicalId: 'a$i', sessionName: 'bench$i', runtime: 'claude-code');

/// Opens a tile's terminal and waits until tmux has drawn its pane (every bench pane says READY).
Future<TerminalLink?> openTile(Host h, int i) async {
  final t = Terminal(maxLines: 100)..resize(100, 30);
  final link = await connectTerminal(h, SeatTarget('rig', seat(i)), t, onInput: (_) {}, alive: () => true, onError: (_) {});
  while (!t.buffer.getText().contains('READY')) {
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
  return link;
}

/// Opens a chat's log, from [from] if given, and waits until it has all it had.
Future<SessionLogTail> openChat(Host h, String path, {int? from}) async {
  final tail = SessionLogTail(h, path);
  if (from != null) tail.resumeFrom(from, truncated: false);
  tail.lines.listen((_) {});
  final size = File(path).lengthSync();
  await tail.start();
  while (tail.committedOffset < size || !tail.caughtUp) {
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
  return tail;
}

void bench(String name, Future<void> Function() body) {
  if (only != null && !only!.contains(name)) return;
  test(name, body, timeout: const Timeout(Duration(minutes: 3)));
}

void main() {
  HttpOverrides.global = null; // the test binding answers every request with 400
  setUp(() async {
    resetSshGates();
    await ctl('/reset');
  });

  bench('exec', () async {
    final h = host();
    final cold = Stopwatch()..start();
    await SshExec.use(h, (s) => s.run('true'));
    cold.stop();
    final warm = <int>[];
    for (var i = 0; i < 9; i++) {
      final w = Stopwatch()..start();
      await SshExec.use(h, (s) => s.run('true'));
      warm.add(w.elapsedMilliseconds);
    }
    report('exec', {'cold': cold.elapsedMilliseconds, 'warm': median(warm)});
  });

  // As in the app: something else (a status poll) has used the computer before.
  bench('terminal', () async {
    final t = <int>[];
    for (var i = 0; i < 5; i++) {
      final h = host();
      await SshExec.use(h, (s) => s.run('true'));
      final w = Stopwatch()..start();
      final link = await openTile(h, 1);
      t.add(w.elapsedMilliseconds);
      await link!.close();
    }
    report('terminal', median(t));
  });

  bench('tiles', () async {
    final h = host();
    await SshExec.use(h, (s) => s.run('true'));
    await ctl('/reset');
    final w = Stopwatch()..start();
    final each = await Future.wait([for (var i = 1; i <= 12; i++) openTile(h, i).then((l) => (l, w.elapsedMilliseconds))]);
    report('tiles', {'all': w.elapsedMilliseconds, 'median': median([for (final e in each) e.$2]), ...await ctl('/stats')});
    for (final (l, _) in each) {
      await l!.close();
    }
  });

  bench('chats', () async {
    final h = host();
    await SshExec.use(h, (s) => s.run('true'));
    await ctl('/reset');
    final w = Stopwatch()..start();
    final tails = await Future.wait([for (var i = 1; i <= 12; i++) openChat(h, '$dir/chat$i.jsonl')]);
    report('chats', {'all': w.elapsedMilliseconds, ...await ctl('/stats')});
    for (final t in tails) {
      await t.close();
    }
  });

  // One chat after another, each already cached: only what is new is read.
  bench('switch', () async {
    final h = host();
    await SshExec.use(h, (s) => s.run('true'));
    final t = <int>[];
    await ctl('/reset');
    for (var i = 1; i <= 8; i++) {
      final path = '$dir/chat$i.jsonl';
      final w = Stopwatch()..start();
      final tail = await openChat(h, path, from: File(path).lengthSync());
      t.add(w.elapsedMilliseconds);
      await tail.close();
    }
    report('switch', {'first': t.first, 'next': median(t.sublist(1)), ...await ctl('/stats')});
  });

  bench('history', () async {
    final w = Stopwatch()..start();
    final tail = await openChat(host(), '$dir/log5.jsonl');
    report('history', {'ms': w.elapsedMilliseconds, ...await ctl('/stats')});
    await tail.close();
  });

  bench('download', () async {
    final h = host();
    await SshExec.use(h, (s) => s.run('true'));
    // How long the UI isolate could not run anything else, at worst.
    var worst = 0, busy = 0;
    final beat = Stopwatch()..start();
    var last = 0;
    final timer = Timer.periodic(const Duration(milliseconds: 4), (_) {
      final now = beat.elapsedMilliseconds, late = now - last - 4;
      if (late > worst) worst = late;
      if (late > 12) busy += late;
      last = now;
    });
    final w = Stopwatch()..start();
    final got = await SshExec.use(h, (s) => s.download('$dir/log5.jsonl'));
    final ms = w.elapsedMilliseconds;
    timer.cancel();
    expect(got.length, File('$dir/log5.jsonl').lengthSync());
    report('download', {'ms': ms, 'worstStall': worst, 'stalled': busy});
  });

  // The longest the UI isolate is held by one connect with a passphrase-protected key, the second time.
  bench('passphrase', () async {
    final h = host(locked: true);
    await (await sshConnect(h)).close();
    var worst = 0, last = 0;
    final beat = Stopwatch()..start();
    final timer = Timer.periodic(const Duration(milliseconds: 4), (_) {
      final now = beat.elapsedMilliseconds;
      if (now - last - 4 > worst) worst = now - last - 4;
      last = now;
    });
    final w = Stopwatch()..start();
    await (await sshConnect(h)).close();
    report('passphrase', {'connect': w.elapsedMilliseconds, 'worstStall': worst});
    timer.cancel();
  });

  bench('lan', () async {
    // The tailnet address takes the SYN and never answers.
    final h = host(address: '100.64.0.5', lan: '127.0.0.1');
    final real = socketConnect;
    socketConnect = (a, p, t) => a.startsWith('100.')
        ? Future.delayed(t, () => throw const SocketException('timed out'))
        : real(a, p, t);
    final w = Stopwatch()..start();
    (await sshSocket(h)).destroy();
    report('lan', w.elapsedMilliseconds);
    socketConnect = real;
  });

  // The network goes without a word: how long until the terminal and the chat notice (60 s at most here).
  bench('deadlink', () async {
    final h = host();
    final t = Terminal(maxLines: 100)..resize(100, 30);
    final terminal = Completer<void>(), chat = Completer<void>();
    final link = await connectTerminal(h, SeatTarget('rig', seat(1)), t, onInput: (_) {}, alive: () => true, onError: (_) {
      if (!terminal.isCompleted) terminal.complete();
    });
    final tail = await openChat(h, '$dir/chat1.jsonl');
    tail.status.listen((s) {
      if (s != 'live' && !chat.isCompleted) chat.complete();
    });
    await Future<void>.delayed(const Duration(seconds: 1));
    await ctl('/hole');
    final w = Stopwatch()..start();
    Future<int?> noticed(Completer<void> c) =>
        c.future.then<int?>((_) => w.elapsedMilliseconds).timeout(const Duration(seconds: 60), onTimeout: () => null);
    final (a, b) = await (noticed(terminal), noticed(chat)).wait;
    report('deadlink', {'terminal': a, 'chat': b});
    await link!.close();
    await tail.close();
  });
}
