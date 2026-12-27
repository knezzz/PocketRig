import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ssh/host_worker.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/ssh/ssh_link.dart';
import 'package:pocket_rig/terminal/transport.dart';
import 'package:pocket_rig/ui/terminal_connection.dart';
import 'package:pocket_rig/ui/terminal_screen.dart';

import 'golden/fixtures.dart';

class _Client implements SSHClient {
  bool closed = false;
  final _done = Completer<void>();
  @override
  bool get isClosed => closed;
  @override
  Future<void> get done => _done.future;
  @override
  Future<void> ping() => Completer<void>().future; // nothing answers
  @override
  Future<void> close() async {
    closed = true;
    if (!_done.isCompleted) _done.complete();
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// A terminal the test can drop.
class _Term implements TerminalTransport {
  final out = StreamController<String>();
  bool closed = false;
  final sent = <String>[];
  @override
  String get label => 't';
  @override
  Stream<String> get output => out.stream;
  @override
  void sendRaw(String data) => sent.add(data);
  @override
  void resize(int cols, int rows) {}
  @override
  Future<void> close() async => closed = true;
}

void main() {
  test('a link that delivers nothing is closed; one that still delivers is left alone', () async {
    final tick = linkTick;
    linkTick = const Duration(milliseconds: 40);
    addTearDown(() => linkTick = tick);
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final peers = <Socket>[];
    server.listen(peers.add);
    Future<(_Client, LiveSocket)> link() async {
      final s = await LiveSocket.connect('127.0.0.1', server.port, const Duration(seconds: 2)) as LiveSocket;
      s.stream.listen((_) {}, onError: (Object _) {});
      final c = _Client();
      watchLink(c, s);
      return (c, s);
    }

    final (quiet, _) = await link();
    final (busy, socket) = await link();
    while (peers.length < 2) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final talk = Timer.periodic(const Duration(milliseconds: 15), (_) => peers[1].add([1]));
    await Future<void>.delayed(const Duration(milliseconds: 500));
    talk.cancel();
    expect(quiet.closed, isTrue);
    expect(busy.closed, isFalse);
    expect(socket.bytesIn, greaterThan(5));
    await busy.close();
  });

  test('keys are decoded once; a wrong passphrase is not remembered as the answer', () async {
    final pem = OpenSSHEd25519KeyPair(Uint8List(32), Uint8List(64), 'test').toPem(passphrase: 'right');
    await expectLater(sshIdentities(pem, 'wrong'), throwsA(anything));
    final a = await sshIdentities(pem, 'right');
    expect(await sshIdentities(pem, 'right'), same(a));
  });

  test('a stalled tailnet: the local network is tried beside it, first answer wins, and the late one is closed', () async {
    final real = socketConnect, wait = raceAfter;
    raceAfter = const Duration(milliseconds: 30);
    addTearDown(() {
      socketConnect = real;
      raceAfter = wait;
    });
    final tailnet = Completer<SSHSocket>(), late = _Socket();
    socketConnect = (a, p, t) => a.startsWith('100.') ? tailnet.future : Future.value(_Socket());
    final h = Host(id: 'race', name: 'm', address: '100.64.0.5', lanAddress: '192.168.1.2', sshUser: 'me');
    await sshSocket(h).timeout(const Duration(seconds: 1));
    expect(sshOverLan(h), isTrue);
    tailnet.complete(late);
    await Future<void>.delayed(Duration.zero);
    expect(late.destroyed, isTrue);
    // Both down: the preferred address's own error.
    final down = Host(id: 'race2', name: 'm', address: '100.64.0.5', lanAddress: '192.168.1.2', sshUser: 'me');
    socketConnect = (a, p, t) => Future.error(SocketException(a));
    await expectLater(sshSocket(down), throwsA(isA<SocketException>().having((e) => e.message, 'message', '100.64.0.5')));
  });

  test('a server that allows two channels: the third goes to another connection, and the first lives on', () async {
    final made = <_Client>[], used = <SSHClient, int>{};
    final pool = SshPool((h) async {
      final c = _Client();
      made.add(c);
      return c;
    });
    Future<int> channel(SSHClient c) async {
      if ((used[c] ?? 0) >= 2) throw SSHChannelOpenError(1, 'open failed');
      return used[c] = (used[c] ?? 0) + 1;
    }

    final h = Host(id: 'h', name: 'h', address: 'a', sshUser: 'u');
    for (var i = 0; i < 6; i++) {
      await pool.openChannel(h, channel);
    }
    expect(made, hasLength(3));
    expect(used.values, everyElement(2));
    expect(made.any((c) => c.closed), isFalse);
    // Refused with nothing else open: that is the server's answer.
    await expectLater(pool.openChannel(Host(id: 'n', name: 'n', address: 'a', sshUser: 'u'), (_) async => throw SSHChannelOpenError(1, 'no')),
        throwsA(isA<SSHChannelOpenError>()));
  });

  test('the history script reads what start() says, on a real shell', () async {
    final dir = Directory.systemTemp.createTempSync('pr-log');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = "${dir.path}/it's a log.jsonl";
    File(path).writeAsStringSync('0123456789');
    Future<(int?, String)> read(LogFollow log) async {
      final out = (await Process.run('sh', ['-c', log.historyScript], stdoutEncoding: null)).stdout as List<int>;
      final nl = out.indexOf(10);
      final size = int.tryParse(String.fromCharCodes(out.take(nl)));
      final zipped = out.sublist(nl + 1);
      return (size, zipped.isEmpty ? '' : String.fromCharCodes(gzip.decode(zipped)));
    }

    for (final (offset, history, from, restarted, want) in [
      (-1, 100, 0, true, '0123456789'),
      (-1, 4, 6, true, '6789'),
      (7, 4, 7, false, '789'),
      (10, 4, 10, false, ''),
      (12, 4, 6, true, '6789'), // rewritten shorter
    ]) {
      final log = LogFollow(path, offset, historyBytes: history);
      final (size, got) = await read(log);
      expect((size, got), (10, want), reason: 'from $offset');
      expect(log.start(size), (from, restarted));
    }
    expect(await read(LogFollow('${dir.path}/none', -1, historyBytes: 4)), (null, ''));
  });

  test('a seat attaches through the login shell, whichever it is', () async {
    final bin = Directory.systemTemp.createTempSync('pr-bin');
    addTearDown(() => bin.deleteSync(recursive: true));
    File('${bin.path}/tmux').writeAsStringSync('#!/bin/sh\nprintf "[%s]" "\$@"\n');
    Process.runSync('chmod', ['+x', '${bin.path}/tmux']);
    for (final shell in ['/bin/sh', '/bin/bash', '/bin/zsh', '/usr/bin/zsh', '/usr/bin/fish'].where((s) => File(s).existsSync())) {
      final r = Process.runSync(shell, ['-c', loginTerminalCommand("exec tmux -u attach -t '=my lead@r'")],
          environment: {'SHELL': shell, 'HOME': bin.path, 'PATH': '${bin.path}:/usr/bin:/bin'});
      // A login shell may reset PATH; then the real tmux (if any) says it has no terminal, which is an attach too.
      expect('${r.stdout}${r.stderr}', anyOf(contains("[-u][attach][-t][=my lead@r]"), contains('not a terminal'), contains('no server')), reason: shell);
    }
  });

  testWidgets('a terminal whose connection drops opens again by itself; one that ended does not; Reconnect closes the old one',
      (tester) async {
    final store = await installFakes();
    final opened = <_Term>[];
    var fail = 0;
    debugOpenTerminal = (h, t) async {
      if (fail > 0) {
        fail--;
        throw const SocketException('no route'); // not "no SSH key saved", which no retry mends
      }
      final t = _Term();
      opened.add(t);
      return t;
    };
    addTearDown(() => debugOpenTerminal = null);
    await tester.pumpWidget(MaterialApp(
        home: phone(store, TerminalScreen(target: SeatTarget('no team', Seat(rigId: '', logicalId: 'a', sessionName: 'a@r', runtime: 'codex'))))));
    await tester.pump();
    await tester.pump();
    expect(opened, hasLength(1));

    fail = 2;
    opened[0].out.addError(const TerminalLost('mini'));
    unawaited(opened[0].out.close());
    await tester.pump();
    await tester.pump();
    expect(find.text('reconnecting…'), findsOneWidget);
    expect(find.text('Session closed'), findsNothing);
    for (final d in TerminalConnection.delays.take(3)) {
      await tester.pump(d);
      await tester.pump();
    }
    expect(opened, hasLength(2), reason: 'two failed tries, then it opened');
    expect(opened[0].closed, isTrue, reason: 'its slot goes back');
    expect(find.text('reconnecting…'), findsNothing);

    unawaited(opened[1].out.close());
    await tester.pump();
    await tester.pump(const Duration(minutes: 1));
    expect(opened, hasLength(2), reason: 'the session ended');
    expect(find.text('Session closed'), findsOneWidget);
    await tester.tap(find.text('Reconnect'));
    await tester.pump();
    await tester.pump();
    expect(opened, hasLength(3));
    expect(opened[1].closed, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    expect(opened[2].closed, isTrue);
  });
}

class _Socket implements SSHSocket {
  bool destroyed = false;
  @override
  void destroy() => destroyed = true;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}
