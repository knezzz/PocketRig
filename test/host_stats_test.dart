import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_stats.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/data/projects.dart' show shQuote;

const _mac = '''login banner
darwin
Mach Virtual Memory Statistics: (page size of 16384 bytes)
Pages free:                               10000.
Pages active:                            200000.
Pages inactive:                          100000.
Pages speculative:                         5000.
Pages wired down:                         50000.
Pages occupied by compressor:             30000.
@@@@
17179869184
8
{ 2.50 2.10 1.90 }
@@@@
Filesystem    1024-blocks      Used Available Capacity iused ifree %iused  Mounted on
/dev/disk3s1   488245288 300000000 150000000    67% 1000 2000    1%   /System/Volumes/Data
@@@@
CPU usage: 5.20% user, 8.10% sys, 86.70% idle
''';

const _linux = '''linux
MemTotal:        8000000 kB
MemFree:          500000 kB
MemAvailable:    2000000 kB
@@@@
0.50 0.40 0.30 1/200 1234
4
@@@@
Filesystem     1024-blocks     Used Available Capacity Mounted on
/dev/sda1         100000000 40000000  60000000      40% /
@@@@
cpu  100 0 100 800 0 0 0 0 0 0
cpu  200 0 200 1000 0 0 0 0 0 0
''';

void main() {
  final at = DateTime.utc(2026, 12, 21, 9);

  test('macOS output: Activity Monitor memory (active + wired + compressed), the Data volume, CPU as 100 - idle, 1-minute load', () {
    final s = parseHostStats(_mac, at)!;
    expect(s.memTotal, 17179869184);
    expect(s.memUsed, (200000 + 50000 + 30000) * 16384);
    expect(s.diskUsed, 300000000 * 1024);
    expect(s.diskTotal, 450000000 * 1024);
    expect(s.cpu, closeTo(13.3, 0.01));
    expect(s.load, 2.5);
    expect(s.cores, 8);
  });

  test('Linux output: MemTotal - MemAvailable, df of /, CPU from the two /proc/stat lines, load and nproc', () {
    final s = parseHostStats(_linux, at)!;
    expect(s.memUsed, 6000000 * 1024);
    expect(s.diskTotal, 100000000 * 1024);
    expect(s.cpu, closeTo(100 * 200 / 400, 0.01), reason: '400 ticks, 200 idle');
    expect(s.load, 0.5);
    expect(s.cores, 4);
  });

  test('Linux CPU is the difference of two readings taken in one run, never the since-boot total: equal readings show nothing', () {
    final same = _linux.replaceFirst('cpu  200 0 200 1000', 'cpu  100 0 100 800');
    expect(parseHostStats(same, at)!.cpu, isNull);
    final once = _linux.split('\n').where((l) => !l.startsWith('cpu  200')).join('\n');
    expect(parseHostStats(once, at)!.cpu, isNull, reason: 'one reading: nothing to subtract');
  });

  test('a host that never answers is dropped after the time limit, not waited for', () async {
    final h = Host(id: 'a', name: 'a', address: 'a', sshUser: 'u');
    final sampler = HostSampler(HostStatsStore(), () => [h], read: (_) => Completer<String>().future);
    expect(sampler.live(h).timeout(const Duration(seconds: 20)), completion(isNull));
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('the real command, run as the remote shell runs it (zsh -c "/bin/sh -c …"), parses on this computer', () async {
    final r = await Process.run('/bin/zsh', ['-c', '/bin/sh -c ${shQuote(hostStatsCommand)}']);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    final s = parseHostStats(r.stdout as String, at);
    expect(s, isNotNull, reason: 'output: ${r.stdout}');
    expect(s!.memTotal, greaterThan(1 << 30));
    expect(s.memUsed, inInclusiveRange(1, s.memTotal));
    expect(s.diskTotal, greaterThan(s.diskUsed));
    expect(s.cores, greaterThan(0));
    if (s.cpu != null) expect(s.cpu, inInclusiveRange(0, 100));
  }, skip: Platform.isMacOS || Platform.isLinux ? false : 'macOS and Linux only', timeout: const Timeout(Duration(seconds: 30)));

  test('output that is not what the command prints is no sample', () {
    expect(parseHostStats('', at), isNull);
    expect(parseHostStats('bash: top: command not found', at), isNull);
  });

  test('the command is one fixed string: no quotes around names, no host data in it', () {
    expect(hostStatsCommand.contains(r'$1'), isFalse);
    expect(hostStatsCommand.contains('rm '), isFalse);
    expect(hostStatsCommand.contains('>'), isFalse, reason: 'it writes nothing');
  });

  test('the store keeps the newest [cap] samples and survives a restart; gaps stay gaps', () async {
    final dir = await Directory.systemTemp.createTemp('hs');
    addTearDown(() => dir.delete(recursive: true));
    final h = Host(id: 'a/b', name: 'x', address: 'x', sshUser: 'u');
    final store = HostStatsStore(dir: dir, cap: 3);
    HostSample at0(int m) => HostSample(at: at.add(Duration(minutes: m)), memUsed: 1, memTotal: 2, diskUsed: 1, diskTotal: 2);
    for (final m in [0, 5, 60, 65]) {
      await store.add(h, at0(m));
    }
    final back = HostStatsStore(dir: dir, cap: 3);
    await back.load(h);
    expect([for (final s in back.samples(h)) s.at.difference(at).inMinutes], [5, 60, 65], reason: 'the 55-minute gap is kept');
  });

  test('a round reads each computer on, one after the other, skips one that fails and one that is off, and does nothing while the app is behind', () async {
    final a = Host(id: 'a', name: 'a', address: 'a', sshUser: 'u');
    final b = Host(id: 'b', name: 'b', address: 'b', sshUser: 'u');
    final off = Host(id: 'c', name: 'c', address: 'c', sshUser: 'u')..enabled = false;
    final store = HostStatsStore();
    final reads = <String>[];
    var front = false;
    final sampler = HostSampler(store, () => [a, b, off],
        gap: Duration.zero, inFront: () => front, now: () => at, read: (h) async {
      reads.add(h.id);
      if (h.id == 'a') throw const SocketException('down');
      return _linux;
    });
    await sampler.round();
    expect(reads, isEmpty, reason: 'in the background');
    front = true;
    await sampler.round();
    expect(reads, ['a', 'b']);
    expect(store.samples(a), isEmpty);
    expect(store.samples(b), hasLength(1));
  });
}
