import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ssh/host_worker.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';

void main() {
  test('twenty chat tails and a sync on one computer share one worker and ONE connect', () async {
    final host = Host(id: 'hw', name: 'Mini', address: '100.1.1.1', sshUser: 'u', privateKeyPem: 'x');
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
    final ids = await Future.wait([for (var i = 0; i < 20; i++) HostWorker.of(host).tail(ports[i].sendPort, '/log/$i', -1, false, 1000)]);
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
}
