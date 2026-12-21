import 'dart:async';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';

/// A worker isolate (as a chat tail is) making one gated connect that holds its slot for 300 ms.
Future<void> _worker((SendPort, SendPort, Host, bool) a) async {
  final (out, gate, host, refuse) = a;
  useSshGate(gate);
  try {
    await sshGated(host, () async {
      out.send('start');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      out.send('end');
      if (refuse) throw StateError('Connection closed before authentication');
      return 1;
    });
    out.send('done');
  } catch (e) {
    out.send('failed: ${e is OpenRigException ? e.message : e}');
  }
}

/// A worker whose connect never ends (a slow handshake), to be killed.
Future<void> _hangingWorker((SendPort, SendPort, Host) a) async {
  final (out, gate, host) = a;
  useSshGate(gate);
  final alive = ReceivePort(); // an open socket keeps a real worker's isolate alive; this does the same
  await sshGated(host, () async {
    out.send('start');
    await Completer<void>().future;
    alive.close();
  });
}

void main() {
  final host = Host(id: 'h', name: 'Mini', address: '100.1.1.1', sshUser: 'u');
  setUp(resetSshGates);
  tearDown(() => sshClock = DateTime.now);

  test('never more than 3 handshakes at once for a computer, and every caller still gets its turn', () async {
    var now = 0, peak = 0, done = 0;
    Future<int> connect() async {
      now++;
      if (now > peak) peak = now;
      await Future<void>.delayed(const Duration(milliseconds: 400));
      now--;
      return ++done;
    }

    final all = await Future.wait([for (var i = 0; i < 9; i++) sshGated(host, connect)]);
    expect(peak, lessThanOrEqualTo(maxHandshakes));
    expect(peak, greaterThan(1), reason: 'they do overlap up to the cap');
    expect(all.length, 9);
    expect(done, 9);
  });

  test('a refusal cools the computer down: fails fast with the reason, then clears', () async {
    var t = DateTime(2026, 12, 21, 9);
    sshClock = () => t;
    var calls = 0;
    Future<int> refused() async {
      calls++;
      throw StateError('Connection closed before authentication');
    }

    await expectLater(sshGated(host, refused), throwsA(isA<StateError>()));
    expect(calls, 1);
    await expectLater(sshGated(host, refused), throwsA(isA<OpenRigException>().having((e) => e.message, 'message', contains('refusing new connections'))));
    expect(calls, 1, reason: 'cooling: no new connection was tried');
    t = t.add(const Duration(seconds: 31));
    await expectLater(sshGated(host, refused), throwsA(isA<StateError>()));
    expect(calls, 2, reason: 'the cool-down passed: one try, and it doubles');
    t = t.add(const Duration(seconds: 31));
    await expectLater(sshGated(host, refused), throwsA(isA<OpenRigException>()), reason: '60 s now');
    t = t.add(const Duration(seconds: 40));
    expect(await sshGated(host, () async => 7), 7);
    await expectLater(sshGated(host, () async => 8), completion(8), reason: 'one success cleared it');
    await expectLater(sshGated(Host(id: 'other', name: 'B', address: 'x', sshUser: 'u'), () async => 1), completion(1));
  });

  test('20 tails in worker isolates never run more than 3 handshakes at once; a refusal one reports cools the rest down', () async {
    final host = Host(id: 'w', name: 'Mini', address: '100.1.1.1', sshUser: 'u');
    final inbox = ReceivePort();
    var running = 0, peak = 0, ended = 0;
    final events = <String>[];
    final all = Completer<void>();
    inbox.listen((m) {
      events.add('$m');
      if (m == 'start') peak = ++running > peak ? running : peak;
      if (m == 'end') running--;
      if (m == 'done' || '$m'.startsWith('failed')) {
        if (++ended == 20) all.complete();
      }
    });
    for (var i = 0; i < 20; i++) {
      await Isolate.spawn(_worker, (inbox.sendPort, sshGatePort, host, false));
    }
    await all.future.timeout(const Duration(seconds: 30));
    inbox.close();
    expect(peak, lessThanOrEqualTo(maxHandshakes));
    expect(events.where((e) => e == 'done').length, 20);
  });

  test('a worker that is refused cools the computer for the others', () async {
    final host = Host(id: 'w2', name: 'Mini', address: '100.1.1.1', sshUser: 'u');
    final inbox = ReceivePort();
    final events = <String>[];
    inbox.listen((m) => events.add('$m'));
    await Isolate.spawn(_worker, (inbox.sendPort, sshGatePort, host, true));
    await Future<void>.delayed(const Duration(seconds: 1));
    await Isolate.spawn(_worker, (inbox.sendPort, sshGatePort, host, false));
    await Future<void>.delayed(const Duration(seconds: 1));
    inbox.close();
    expect(events.where((e) => e == 'start').length, 1, reason: 'the second worker never connected');
    expect(events.any((e) => e.contains('refusing new connections')), isTrue, reason: '$events');
  });

  test('workers killed while holding a slot (a chat closed mid-connect) give it back: a main-isolate connect still goes through', () async {
    final host = Host(id: 'k', name: 'Mini', address: '100.1.1.1', sshUser: 'u');
    final inbox = ReceivePort();
    var started = 0;
    final three = Completer<void>();
    inbox.listen((m) {
      if (m == 'start' && ++started == 3) three.complete();
    });
    final workers = [for (var i = 0; i < 3; i++) await Isolate.spawn(_hangingWorker, (inbox.sendPort, sshGatePort, host))];
    await three.future.timeout(const Duration(seconds: 10));
    // A fourth and fifth are queued behind them, then everything is killed.
    final queued = [for (var i = 0; i < 2; i++) await Isolate.spawn(_hangingWorker, (inbox.sendPort, sshGatePort, host))];
    await Future<void>.delayed(const Duration(milliseconds: 300));
    for (final w in [...workers, ...queued]) {
      w.kill(priority: Isolate.immediate);
    }
    expect(await sshGated(host, () async => 5).timeout(const Duration(seconds: 5)), 5);
    expect(started, 3, reason: 'the queued ones never connected');
    inbox.close();
  });
}
