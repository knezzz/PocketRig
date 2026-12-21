import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';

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
}
