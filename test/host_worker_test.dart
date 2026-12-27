import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart' show OpenSSHEd25519KeyPair, SSHChannelOpenError;
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ssh/host_worker.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';

void main() {
  test('twenty chat tails and a sync on one computer share one worker and ONE connect', () async {
    // A key that parses: it is read before anything connects.
    final pem = OpenSSHEd25519KeyPair(Uint8List(32), Uint8List(64), 'test').toPem();
    final host = Host(id: 'hw', name: 'Mini', address: '100.1.1.1', sshUser: 'u', privateKeyPem: pem);
    var connects = 0;
    socketConnect = (a, p, t) async {
      connects++;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      throw const SocketException('no route');
    };
    final w = HostWorker.of(host);
    // The worker's loop runs in this isolate here, so the connect hook above is the one it uses.
    HostWorker.spawn = (w, from) async {
      unawaited(hostWorkerMain((from, w.host, null)));
      return null;
    };
    addTearDown(() {
      socketConnect = (a, p, t) => throw StateError('no socket in tests');
      w.close();
      resetSshGates();
    });
    final before = HostWorker.spawns;
    final ports = [for (var i = 0; i < 20; i++) ReceivePort()];
    final msgs = [for (var i = 0; i < 20; i++) <Object?>[]];
    for (var i = 0; i < 20; i++) {
      ports[i].listen(msgs[i].add);
    }
    final ids = await Future.wait([for (var i = 0; i < 20; i++) HostWorker.of(host).tail(ports[i].sendPort, LogFollow('/log/$i', -1, historyBytes: 1000))]);
    final sync = HostWorker.of(host).run('echo hi').catchError((Object _) => Uint8List(0));
    await sync;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(HostWorker.spawns - before, 1, reason: 'one worker isolate for all twenty');
    expect(connects, 1, reason: 'one connection attempt shared by all of them');
    expect(ids.toSet().length, 20);
    for (final m in msgs) {
      expect(m.last, isNull, reason: 'each tail was told it ended (it reconnects)');
      expect(m.whereType<String>(), isNotEmpty, reason: 'and got the reason');
    }
  });

  group('on fake connections', () {
    final made = <_FakeClient>[];
    late HostWorker w;
    setUp(() {
      made.clear();
      HostWorker.spawn = (w, from) async {
        unawaited(hostWorkerMain((from, w.host, null)));
        return null;
      };
      debugClientFor = (h) async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return _FakeClient()..also(made.add);
      };
    });
    tearDown(() {
      debugClientFor = null;
      w.close();
      resetSshGates();
    });
    Host mk(String id) => Host(id: id, name: 'Mini', address: '100.1.1.1', sshUser: 'u', privateKeyPem: 'x');

    Future<(int, ReceivePort, List<Object?>)> tailOf(Host h, int i) async {
      final port = ReceivePort();
      final msgs = <Object?>[];
      port.listen(msgs.add);
      final id = await HostWorker.of(h).tail(port.sendPort, LogFollow('/log/$i', -1, historyBytes: 1000));
      return (id, port, msgs);
    }

    test('twenty tails spread over at least 3 connections, never more than 8 channels on one', () async {
      final h = mk('f1');
      w = HostWorker.of(h);
      final all = await Future.wait([for (var i = 0; i < 20; i++) tailOf(h, i)]);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(made.length, greaterThanOrEqualTo(3));
      expect(made.every((c) => c.peak <= maxChannels), isTrue, reason: made.map((c) => c.peak).toString());
      for (final (_, _, msgs) in all) {
        expect(msgs, contains(true), reason: 'every tail is streaming');
      }
    });

    test('a failed sync run leaves the other tails alive and the connection open', () async {
      final h = mk('f2');
      w = HostWorker.of(h);
      final t = [for (var i = 0; i < 3; i++) await tailOf(h, i)];
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await expectLater(HostWorker.of(h).run('FAIL'), throwsA(anything));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(made.single.closed, isFalse, reason: 'the link answers: it stays');
      for (final (_, _, msgs) in t) {
        expect(msgs.contains(null), isFalse, reason: 'no tail was ended by another job failing');
      }
      expect((await HostWorker.of(h).run('echo ok')).isNotEmpty, isTrue);
    });

    test('runs that outlive the limit have their channels closed, and the next runs open theirs', () async {
      final old = runLimit;
      runLimit = const Duration(milliseconds: 150);
      addTearDown(() => runLimit = old);
      final h = mk('f4');
      w = HostWorker.of(h);
      // Twelve hung commands (more than sshd's 10 channels): at the limit each is closed, not just forgotten.
      final hung = [for (var i = 0; i < 12; i++) HostWorker.of(h).run('HANG').then((_) => 'ok', onError: (Object e) => 'timeout')];
      expect(await Future.wait(hung), everyElement('timeout'));
      expect(made.fold<int>(0, (n, c) => n + c.open), 0, reason: 'every channel was closed at the limit');
      final quick = await Future.wait([for (var i = 0; i < 10; i++) HostWorker.of(h).run('echo hi').then((_) => 'ok', onError: (Object e) => '$e')]);
      expect(quick, everyElement('ok'), reason: 'no SSHChannelOpenError');
      expect(made.every((c) => c.peak <= 10), isTrue);
    });

    test('a channel open that never answers on a silent link drops the connection: a new one within 1-2 runs', () async {
      final old = runLimit;
      runLimit = const Duration(milliseconds: 300);
      addTearDown(() => runLimit = old);
      debugClientFor = (h) async => _FakeClient()
        ..silent = made.isEmpty
        ..also(made.add);
      final h = mk('f6');
      w = HostWorker.of(h);
      final first = await HostWorker.of(h).run('echo hi', timeout: const Duration(milliseconds: 2300)).then((_) => 'ok', onError: (Object e) => 'timeout');
      expect(first, 'timeout');
      await Future<void>.delayed(const Duration(milliseconds: 3300)); // failed() waits 3 s for the ping
      expect(made.first.closed, isTrue, reason: 'the silent connection was pinged, found dead and closed');
      final next = await HostWorker.of(h).run('echo hi', timeout: const Duration(milliseconds: 2300)).then((_) => 'ok', onError: (Object e) => 'timeout');
      expect(next, 'ok');
      expect(made, hasLength(2), reason: 'a fresh connection, not 8 hung runs later');
    });

    test('a refused channel open drops the connection (it still answers pings) and the next tail connects anew', () async {
      debugClientFor = (h) async => _FakeClient()
        ..refuse = made.isEmpty
        ..also(made.add);
      final h = mk('f5');
      w = HostWorker.of(h);
      final (_, _, first) = await tailOf(h, 0);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(first.whereType<String>(), isNotEmpty, reason: 'the tail was told why, and will retry');
      final (_, _, second) = await tailOf(h, 1);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(made, hasLength(2), reason: 'the refusing connection was dropped, not reused');
      expect(second, contains(true), reason: 'streaming on the fresh one');
    });

    test('a server that allows two channels: the jobs past them go to other connections, and none is dropped', () async {
      debugClientFor = (h) async => _FakeClient()
        ..max = 2
        ..also(made.add);
      final h = mk('f7');
      w = HostWorker.of(h);
      final all = await Future.wait([for (var i = 0; i < 6; i++) tailOf(h, i)]);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      for (final (_, _, msgs) in all) {
        expect(msgs, contains(true));
        expect(msgs, isNot(contains(null)), reason: 'no tail ended because another was refused');
      }
      expect(made.any((c) => c.closed), isFalse);
      expect(made.every((c) => c.peak <= 2), isTrue);
    });

    test('a tail stopped while it connects or measures leaves no channel open', () async {
      final h = mk('f3');
      w = HostWorker.of(h);
      final (id, _, msgs) = await tailOf(h, 0);
      HostWorker.of(h).stop(id); // before the connection even exists
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(made.single.open, 0);
      expect(msgs, isNot(contains(true)));
      final (id2, _, _) = await tailOf(h, 1);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      made.single.slowRun = true; // its wc takes a while: stop lands in the middle
      final (id3, _, msgs3) = await tailOf(h, 2);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      HostWorker.of(h).stop(id3);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(msgs3, isNot(contains(true)), reason: 'it never started streaming');
      HostWorker.of(h).stop(id2);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(made.single.open, 0, reason: 'every channel was closed');
    });
  });
}

extension _Also<T> on T {
  void also(void Function(T) f) => f(this);
}

class _FakeSession {
  _FakeSession(this._c);
  final _FakeClient _c;
  final _out = StreamController<Uint8List>();
  Stream<Uint8List> get stdout => _out.stream;
  Stream<Uint8List> get stderr => const Stream.empty();
  bool _closed = false;
  void close() {
    if (_closed) return;
    _closed = true;
    _c.open--;
    _out.close();
  }
}

class _FakeClient {
  int open = 0, peak = 0, max = 10;
  bool closed = false, slowRun = false, refuse = false, silent = false;
  bool get isClosed => closed;
  void _use() {
    open++;
    if (open > peak) peak = open;
  }

  Future<Uint8List> run(String script, {bool stderr = true}) async {
    _use();
    try {
      await Future<void>.delayed(slowRun ? const Duration(milliseconds: 150) : const Duration(milliseconds: 5));
      if (script == 'FAIL') throw StateError('the command failed');
      return Uint8List.fromList(script.startsWith('wc') ? '100\n'.codeUnits : 'ok'.codeUnits);
    } finally {
      open--;
    }
  }

  Future<_FakeSession> execute(String cmd) async {
    if (silent) return Completer<_FakeSession>().future; // the open never answers
    if (refuse) throw SSHChannelOpenError(2, 'open failed'); // every channel leaked: the link still answers pings
    if (max < 10 && open >= max) throw SSHChannelOpenError(2, 'open failed');
    if (open >= 10) throw StateError('SSHChannelOpenError: open failed'); // sshd's MaxSessions
    _use();
    if (slowRun) await Future<void>.delayed(const Duration(milliseconds: 150));
    final s = _FakeSession(this);
    // A sync run answers (or fails, or hangs); a tail streams until it is closed.
    if (!cmd.startsWith('exec 3<&0') && !cmd.contains('HANG')) {
      Future<void>.delayed(const Duration(milliseconds: 5), () {
        if (s._closed) return;
        if (cmd.contains('FAIL')) {
          s._out.addError(StateError('the command failed'));
        } else {
          s._out.add(Uint8List.fromList('ok'.codeUnits));
        }
        s.close();
      });
    }
    return s;
  }

  Future<void> ping() async {
    if (silent) await Completer<void>().future;
  }
  void close() => closed = true;
}
