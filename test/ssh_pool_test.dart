import 'dart:async';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/api/openrig_client.dart' show OpenRigException;
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';

class FakeClient implements SSHClient {
  bool closed = false;
  Duration? slowPing;
  bool hung = false; // a silently dead link: ping never answers
  bool refuse = false; // every channel open is refused, the link itself answering pings
  @override
  bool get isClosed => closed;
  @override
  Future<void> ping() =>
      hung ? Completer<void>().future : (slowPing == null ? Future.value() : Future.delayed(slowPing!));
  final hungRun = Completer<Uint8List>();

  /// Channels open on the fake sshd: past 10 it refuses, as sshd's MaxSessions does.
  int open = 0, peak = 0;
  final sessions = <_FakeSession>[];
  @override
  Future<SSHSession> execute(String command, {SSHPtyConfig? pty, SSHX11Config? x11, Map<String, String>? environment}) async {
    if (refuse) throw SSHChannelOpenError(2, 'open failed');
    if (open >= 10) throw StateError('SSHChannelOpenError: open failed');
    open++;
    if (open > peak) peak = open;
    final s = _FakeSession(this);
    sessions.add(s);
    // The command ends when [hungRun] completes (a closed client completes it too, as dartssh2 does).
    hungRun.future.then((b) {
      if (!s.closed) s.out.add(b);
      s.close();
    });
    return s;
  }
  @override
  Future<SftpClient> sftp() => Completer<SftpClient>().future; // never answers
  @override
  Future<void> close() async {
    closed = true;
    if (!hungRun.isCompleted) hungRun.complete(Uint8List(0)); // as dartssh2 does
  }
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeSession implements SSHSession {
  _FakeSession(this.client);
  final FakeClient client;
  final out = StreamController<Uint8List>();
  final err = StreamController<Uint8List>();
  final _done = Completer<void>();
  bool closed = false;
  @override
  Stream<Uint8List> get stdout => out.stream;
  @override
  Stream<Uint8List> get stderr => err.stream;
  @override
  Future<void> get done => _done.future;
  @override
  void close() {
    if (closed) return;
    closed = true;
    client.open--;
    out.close();
    err.close();
    _done.complete();
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Host host([String id = 'h']) => Host(id: id, name: id, address: 'a', sshUser: 'u');

void main() {
  late List<FakeClient> made;
  SshPool pool({int max = 8}) => SshPool(busyPing: const Duration(milliseconds: 300), (h) async {
        final c = FakeClient();
        made.add(c);
        return c;
      }, maxLeases: max);
  setUp(() => made = []);

  test('a call that times out closes its channel: fourteen in a row never reach sshd\'s ten', () async {
    final c = FakeClient();
    final ssh = SshExec.over(c, host());
    for (var i = 0; i < 14; i++) {
      await expectLater(ssh.run('sleep 1000', timeout: const Duration(milliseconds: 30)), throwsA(isA<TimeoutException>()));
    }
    expect(c.open, 0, reason: 'each timed-out call closed its channel');
    expect(c.peak, 1);
  });

  test('sixteen calls at once on one connection take at most eight channels; the rest wait, none is refused', () async {
    final c = FakeClient();
    final ssh = SshExec.over(c, host());
    final calls = [for (var i = 0; i < 16; i++) ssh.run('echo $i').then((_) => 'ok', onError: (Object e) => '$e')];
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(c.open, channelsPerConnection, reason: 'the others wait for a slot');
    c.hungRun.complete(Uint8List(0)); // the commands end
    expect(await Future.wait(calls), everyElement('ok'));
    expect(c.peak, channelsPerConnection);
    expect(c.open, 0);
  });

  test('a call whose caller gave up keeps its slot until the channel ends, so later calls wait instead of failing', () async {
    final c = FakeClient();
    final ssh = SshExec.over(c, host());
    // Eight calls dropped by their callers' own timeout (no close): their channels are still open.
    for (var i = 0; i < channelsPerConnection; i++) {
      unawaited(ssh.run('sleep 1000').timeout(const Duration(milliseconds: 20), onTimeout: () => ''));
    }
    await Future<void>.delayed(const Duration(milliseconds: 80));
    final ninth = ssh.run('echo hi').then((_) => 'ok', onError: (Object e) => '$e');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(c.open, channelsPerConnection, reason: 'the ninth waits; sshd never sees more than the cap');
    c.hungRun.complete(Uint8List(0));
    expect(await ninth, 'ok');
  });

  test('a call that times out while queued for a slot never opens its channel later', () async {
    final c = FakeClient();
    final ssh = SshExec.over(c, host());
    for (var i = 0; i < channelsPerConnection; i++) {
      unawaited(ssh.run('hold $i').then((_) {}, onError: (Object _) {}));
    }
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(c.open, channelsPerConnection);
    await expectLater(ssh.run('stats', timeout: const Duration(milliseconds: 30)), throwsA(isA<TimeoutException>()));
    c.sessions.first.close(); // a holder ends: its slot goes to the next waiter, which has given up
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(c.sessions, hasLength(channelsPerConnection), reason: 'the abandoned call opened nothing');
    expect(c.open, channelsPerConnection - 1);
    // ...and the slot is free for a real call.
    unawaited(ssh.run('next').then((_) {}, onError: (Object _) {}));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(c.sessions, hasLength(channelsPerConnection + 1));
    c.hungRun.complete(Uint8List(0));
  });

  test('a terminal shell takes a slot too, so execs wait for it rather than overrun sshd', () async {
    final c = FakeClient();
    final ssh = SshExec.over(c, host());
    final release = await takeSlot(c); // a shell
    for (var i = 0; i < channelsPerConnection - 1; i++) {
      unawaited(ssh.run('hold $i').then((_) {}, onError: (Object _) {}));
    }
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(c.open, channelsPerConnection - 1);
    unawaited(ssh.run('one more').then((_) {}, onError: (Object _) {}));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(c.open, channelsPerConnection - 1, reason: 'the shell holds the eighth slot');
    release();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(c.open, channelsPerConnection);
    c.hungRun.complete(Uint8List(0));
  });

  test('a second lease reuses the connection', () async {
    final p = pool();
    final a = await p.lease(host());
    p.release(a);
    final b = await p.lease(host());
    expect(b, same(a));
    expect(made, hasLength(1));
  });

  test('parallel first leases share one connect; hosts do not share', () async {
    final p = pool();
    final both = await Future.wait([p.lease(host()), p.lease(host())]);
    expect(both[0], same(both[1]));
    await p.lease(host('other'));
    expect(made, hasLength(2));
  });

  test('past the lease limit it opens another connection', () async {
    final p = pool(max: 2);
    final cs = [for (var i = 0; i < 3; i++) await p.lease(host())];
    expect(made, hasLength(2));
    expect(cs[2], isNot(same(cs[0])));
  });

  test('a dead link is dropped by failed(), even while a lease is held', () async {
    final p = pool();
    final a = await p.lease(host());
    (a as FakeClient).hung = true;
    await p.failed(a); // the 3 s ping times out
    expect(a.closed, isTrue);
    expect(p.open, 0);
    final live = await p.lease(host());
    await p.failed(live);
    expect((live as FakeClient).closed, isFalse, reason: 'a live client stays');
  });

  test('a refused channel open drops the connection although it still answers pings, and the call runs once on a fresh one', () async {
    final p = pool();
    final old = SshExec.pool;
    SshExec.pool = p;
    addTearDown(() => SshExec.pool = old);
    final bad = await p.lease(host()) as FakeClient..refuse = true; // its slots all leaked: pings still answer
    final ssh = SshExec.over(bad, host());
    unawaited(Future<void>.delayed(const Duration(milliseconds: 20), () => made.last.hungRun.complete(Uint8List(0))));
    await ssh.run('echo hi').timeout(const Duration(seconds: 10));
    expect(bad.closed, isTrue, reason: 'dropped, not kept on the strength of a ping');
    expect(made, hasLength(2), reason: 'the retry leased a new connection');
    expect(made.last.sessions, hasLength(1), reason: 'and ran there, once');
    ssh.close();
  });

  test('two calls on one SshExec that both hit a refused open share one new lease, so closing it lets the connection idle out', () async {
    final p = SshPool(idleAfter: const Duration(milliseconds: 100), (h) async {
      final c = FakeClient();
      made.add(c);
      return c;
    });
    final old = SshExec.pool;
    SshExec.pool = p;
    addTearDown(() => SshExec.pool = old);
    final bad = await p.lease(host()) as FakeClient..refuse = true;
    final ssh = SshExec.over(bad, host());
    final both = Future.wait([ssh.run('a'), ssh.run('b')]);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    made.last.hungRun.complete(Uint8List(0));
    await both.timeout(const Duration(seconds: 10));
    expect(made, hasLength(2));
    ssh.close();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(p.open, 0, reason: 'one lease taken, one released: the connection idles out (a lost lease keeps it for good)');
  });

  test('SshExec.run on a dead link throws within the watchdog window instead of hanging', () async {
    final p = pool();
    final old = (SshExec.pool, SshExec.watchdog);
    SshExec.pool = p;
    SshExec.watchdog = const Duration(milliseconds: 100);
    addTearDown(() {
      SshExec.pool = old.$1;
      SshExec.watchdog = old.$2;
    });
    final c = await p.lease(host()) as FakeClient..hung = true;
    await expectLater(SshExec.over(c, host()).run('echo hi').timeout(const Duration(seconds: 10)), throwsA(isA<OpenRigException>()));
    expect(c.closed, isTrue);
    expect(p.open, 0);
  });

  test('SFTP on a dead link under a held lease throws too, and a held lease is still pinged by the next lease', () async {
    final p = pool();
    final old = (SshExec.pool, SshExec.watchdog);
    SshExec.pool = p;
    SshExec.watchdog = const Duration(milliseconds: 100);
    addTearDown(() {
      SshExec.pool = old.$1;
      SshExec.watchdog = old.$2;
    });
    final c = await p.lease(host()) as FakeClient..hung = true; // still held: never released
    await expectLater(SshExec.over(c, host()).download('/x.png').timeout(const Duration(seconds: 10)), throwsA(isA<OpenRigException>()));
    expect(c.closed, isTrue);

    final p2 = SshPool((h) async {
      final n = FakeClient();
      made.add(n);
      return n;
    }, staleAfter: Duration.zero);
    final held = await p2.lease(host()); // the tunnel's lease, kept
    (held as FakeClient).hung = true;
    final next = await p2.lease(host());
    expect(next, isNot(same(held)), reason: 'the dead client is replaced although a lease is held');
  });

  test('a slow ping (a transfer in progress) does not drop a healthy client', () async {
    final p = SshPool(busyPing: const Duration(seconds: 2), (h) async => FakeClient());
    final c = await p.lease(host()) as FakeClient;
    c.slowPing = const Duration(milliseconds: 500);
    expect(await p.failed(c), isFalse);
    expect(c.closed, isFalse);
  });

  test('an idle client is pinged before reuse and replaced when it is dead', () async {
    final p = SshPool((h) async {
      final c = FakeClient();
      made.add(c);
      return c;
    }, staleAfter: Duration.zero);
    final a = await p.lease(host());
    p.release(a);
    (a as FakeClient).hung = true;
    final b = await p.lease(host());
    expect(b, isNot(same(a)));
  });

  test('a connection the server closed is replaced', () async {
    final p = pool();
    final a = await p.lease(host());
    p.release(a);
    (a as FakeClient).closed = true;
    final b = await p.lease(host());
    expect(b, isNot(same(a)));
    expect(p.open, 1);
  });

  test('released while closed is dropped; a failed connect leaves nothing behind', () async {
    final p = pool();
    final a = await p.lease(host());
    (a as FakeClient).closed = true;
    p.release(a);
    expect(p.open, 0);

    final bad = SshPool((h) async => throw StateError('no route'));
    await expectLater(bad.lease(host()), throwsStateError);
    expect(bad.open, 0);
  });

  test('it closes after sitting idle, not while leased', () async {
    final p = SshPool((h) async => FakeClient(), idleAfter: const Duration(milliseconds: 60));
    final c = await p.lease(host()) as FakeClient;
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(c.closed, isFalse, reason: 'still leased');
    p.release(c);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(c.closed, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(c.closed, isTrue);
    expect(p.open, 0);
  });
}
