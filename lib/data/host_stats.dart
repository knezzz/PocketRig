import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models.dart';
import '../ssh/ssh_exec.dart';
import 'projects.dart' show shQuote;

/// One reading of a computer: memory, the main disk, CPU and load. Bytes are bytes; [cpu] is a percent; [at] is UTC.
class HostSample {
  const HostSample({required this.at, required this.memUsed, required this.memTotal, required this.diskUsed, required this.diskTotal, this.cpu, this.load, this.cores});
  final DateTime at;
  final int memUsed, memTotal, diskUsed, diskTotal;
  final double? cpu, load;
  final int? cores;

  Map<String, Object?> toJson() => {'t': at.millisecondsSinceEpoch, 'mu': memUsed, 'mt': memTotal, 'du': diskUsed, 'dt': diskTotal, 'c': cpu, 'l': load, 'n': cores};

  static HostSample? fromJson(Object? j) {
    if (j is! Map) return null;
    try {
      return HostSample(
        at: DateTime.fromMillisecondsSinceEpoch(j['t'] as int, isUtc: true),
        memUsed: j['mu'] as int,
        memTotal: j['mt'] as int,
        diskUsed: j['du'] as int,
        diskTotal: j['dt'] as int,
        cpu: (j['c'] as num?)?.toDouble(),
        load: (j['l'] as num?)?.toDouble(),
        cores: j['n'] as int?,
      );
    } catch (_) {
      return null;
    }
  }
}

/// The one read-only command a sample runs, the same text for every computer: a fixed string with no names in it. It prints the
/// system's own counters between `@@@@` lines (not `==`: zsh reads a word starting with `=` as a command lookup) (macOS: vm_stat, sysctl, df, top; Linux: /proc and df), and the app does the sums.
const hostStatsCommand = r'''if [ "$(uname -s)" = Darwin ]; then echo darwin; vm_stat; echo @@@@; sysctl -n hw.memsize hw.ncpu vm.loadavg; echo @@@@; df -k /System/Volumes/Data; echo @@@@; top -l 1 -n 0 -s 0 | grep 'CPU usage'; else echo linux; cat /proc/meminfo; echo @@@@; cat /proc/loadavg; nproc; echo @@@@; df -kP /; echo @@@@; head -1 /proc/stat; sleep 1; head -1 /proc/stat; fi''';

/// What [hostStatsCommand] printed, as a sample at [at]; null when it is not what the command prints (so a broken host adds nothing).
HostSample? parseHostStats(String out, DateTime at) {
  try {
    final parts = out.split(RegExp(r'^@@@@\s*$', multiLine: true));
    // The OS line can come after a shell's banner.
    final os = RegExp(r'^(darwin|linux)\s*$', multiLine: true).firstMatch(parts.first);
    if (parts.length < 4 || os == null) return null;
    final mac = os.group(1) == 'darwin';
    final head = parts.first.substring(os.end);
    parts[0] = head;
    int disk(String df, int field) => int.parse(df.trim().split('\n').last.trim().split(RegExp(r'\s+'))[field]) * 1024;
    if (mac) {
      final page = int.parse(RegExp(r'page size of (\d+) bytes').firstMatch(head)!.group(1)!);
      int pages(String key) => int.parse(RegExp('$key:\\s+(\\d+)').firstMatch(head)!.group(1)!);
      // Activity Monitor's "Memory Used": app memory and wired, and what the compressor holds.
      final used = (pages('Pages active') + pages('Pages wired down') + pages('Pages occupied by compressor')) * page;
      final sys = parts[1].trim().split(RegExp(r'\s+'));
      final total = int.parse(sys[0]);
      final cores = int.parse(sys[1]);
      final load = double.parse(sys[3]);
      final usedDisk = disk(parts[2], 2), freeDisk = disk(parts[2], 3);
      final idle = RegExp(r'([\d.]+)% idle').firstMatch(parts[3]);
      return HostSample(
          at: at, memUsed: used.clamp(0, total), memTotal: total, diskUsed: usedDisk, diskTotal: usedDisk + freeDisk,
          cpu: idle == null ? null : (100 - double.parse(idle.group(1)!)).clamp(0, 100), load: load, cores: cores);
    }
    int kb(String key) => int.parse(RegExp('$key:\\s+(\\d+) kB').firstMatch(parts[0])!.group(1)!) * 1024;
    final total = kb('MemTotal');
    final used = total - kb('MemAvailable');
    final la = parts[1].trim().split(RegExp(r'\s+'));
    final usedDisk = disk(parts[2], 2), freeDisk = disk(parts[2], 3);
    final cpu = parts[3].trim().split('\n');
    double? pct;
    if (cpu.length >= 2) {
      List<int> t(String l) => l.trim().split(RegExp(r'\s+')).skip(1).map(int.parse).toList();
      final a = t(cpu[0]), b = t(cpu[1]);
      final all = b.fold<int>(0, (s, v) => s + v) - a.fold<int>(0, (s, v) => s + v);
      final idle = (b[3] + (b.length > 4 ? b[4] : 0)) - (a[3] + (a.length > 4 ? a[4] : 0));
      if (all > 0) pct = (100 * (all - idle) / all).clamp(0, 100).toDouble();
    }
    return HostSample(
        at: at, memUsed: used.clamp(0, total), memTotal: total, diskUsed: usedDisk, diskTotal: usedDisk + freeDisk,
        cpu: pct, load: double.parse(la[0]), cores: int.parse(la.last));
  } catch (_) {
    return null;
  }
}

/// The samples of each computer, newest last, capped at [cap] (7 days at one every 5 minutes), in a JSON file per computer in the
/// app's support folder so a restart keeps them. A gap while the app was closed is a gap in the times, not made-up points.
class HostStatsStore {
  HostStatsStore({this.dir, this.cap = 2016});
  Directory? dir;
  final int cap;
  final _all = <String, List<HostSample>>{};
  final changed = ValueNotifier<int>(0);

  /// Boards and tests put readings in directly.
  @visibleForTesting
  void putForTest(Host h, HostSample s) => (_all[h.id] ??= []).add(s);

  @visibleForTesting
  void clear(Host h) => _all[h.id] = [];

  List<HostSample> samples(Host h) => _all[h.id] ?? const [];
  HostSample? latest(Host h) => samples(h).lastOrNull;

  File? _file(Host h) => dir == null ? null : File('${dir!.path}/host_stats_${h.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}.json');

  Future<void> load(Host h) async {
    if (_all.containsKey(h.id)) return;
    final f = _file(h);
    try {
      final j = f != null && await f.exists() ? jsonDecode(await f.readAsString()) : null;
      _all[h.id] = (j is List ? j : const []).map(HostSample.fromJson).whereType<HostSample>().toList();
    } catch (_) {
      _all[h.id] = [];
    }
    changed.value++;
  }

  Future<void> add(Host h, HostSample s) async {
    final list = _all.putIfAbsent(h.id, () => []);
    list.add(s);
    if (list.length > cap) list.removeRange(0, list.length - cap);
    changed.value++;
    try {
      final f = _file(h);
      if (f != null) {
        // A tmp file renamed over it, so a crash mid-write never leaves half a history.
        final tmp = File('${f.path}.tmp');
        await tmp.writeAsString(jsonEncode([for (final e in list) e.toJson()]));
        await tmp.rename(f.path);
      }
    } catch (_) {} // a full disk loses the history on disk, never the app
  }
}

/// Reads every connected computer every [every], one after the other [gap] apart (never all in the same second), through the shared SSH
/// pool ([SshExec.use]) and keeps the sample. A computer that cannot be reached is skipped without a word. On a phone nothing runs while
/// the app is in the background.
class HostSampler {
  HostSampler(this.store, this.hosts, {this.every = const Duration(minutes: 5), this.gap = const Duration(seconds: 8), this.read, bool Function()? inFront, DateTime Function()? now})
      : _inFront = inFront ?? (() => true),
        _now = now ?? (() => DateTime.now().toUtc());
  final HostStatsStore store;
  final List<Host> Function() hosts;
  final Duration every, gap;
  final Future<String> Function(Host host)? read;
  final bool Function() _inFront;
  final DateTime Function() _now;
  Timer? _timer;
  bool _round = false;

  /// Starts sampling: a first round soon, then each [every].
  void start() {
    _timer ??= Timer.periodic(every, (_) => round());
    Timer(const Duration(seconds: 15), round);
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// The numbers now, not stored (the open page's live refresh); null when the computer does not answer.
  Future<HostSample?> live(Host h) async {
    try {
      return parseHostStats(await _read(h), _now());
    } catch (_) {
      return null;
    }
  }

  /// 15 s at most: top takes about 4 s, and a slow host must not hold a pooled channel.
  Future<String> _read(Host h) =>
      (read != null ? read!(h) : SshExec.use(h, (ssh) => ssh.run('/bin/sh -c ${shQuote(hostStatsCommand)}', logOutput: false, timeout: const Duration(seconds: 15)))).timeout(const Duration(seconds: 15));

  /// One round over the computers that are on.
  Future<void> round() async {
    if (_round || !_inFront()) return;
    _round = true;
    try {
      var first = true;
      for (final h in hosts().where((h) => h.enabled)) {
        if (!_inFront()) return;
        if (!first) await Future<void>.delayed(gap);
        first = false;
        await store.load(h);
        final s = await live(h);
        if (s != null) await store.add(h, s);
      }
    } finally {
      _round = false;
    }
  }
}

/// The samples and the sampler the app runs, started in main.
final hostStats = HostStatsStore();
