import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../data/projects.dart' show shQuote;
import '../models.dart';
import 'package:dartssh2/dartssh2.dart' show SSHChannelOpenError;

import 'host_keys.dart';
import 'ssh_exec.dart';

/// One SSH worker isolate per computer, for everything that reads a lot over SSH: every chat's log tail and the chat sync run as
/// channels on its ONE connection (decrypting a 25 MB log on the UI isolate would freeze the app, so the connection lives off
/// it). Twenty open chats are one connection, not twenty. Closes [idleAfter] after the last job.
///
/// A tail's messages go straight to the port the tail gave: `(offset, restarted, end)`, `true` once streaming, the bytes, a String
/// on failure, and `null` when it ended.
class HostWorker {
  HostWorker._(this.host, this.key);
  final Host host;
  final String key;

  static final _all = <String, HostWorker>{};

  /// Changes with the host's connection settings and its pinned key: the worker connects with a copy.
  static String keyOf(Host h) => '${SshPool.keyOf(h)}|${h.hostKeyFingerprint}';

  /// The worker for [host]; one whose host was edited is replaced (it connects with the new settings).
  static HostWorker of(Host host) {
    final k = keyOf(host);
    final old = _all[host.id];
    if (old != null && old.key == k) return old;
    old?.close();
    return _all[host.id] = HostWorker._(host, k);
  }

  static const idleAfter = Duration(minutes: 2);

  /// Starts the worker isolate; tests swap in one that runs [hostWorkerMain] in place.
  static Future<Isolate?> Function(HostWorker w, SendPort from) spawn = (w, from) =>
      Isolate.spawn(hostWorkerMain, (from, w.host, w.host.isLocal ? null : sshGatePort), onExit: from);

  Isolate? _isolate;
  SendPort? _to;
  ReceivePort? _from;
  Future<void>? _starting;
  final _runs = <int, Completer<Uint8List>>{};
  final _tails = <int, SendPort>{};
  int _id = 0;
  Timer? _idle;

  /// Jobs running now (tests).
  int get jobs => _runs.length + _tails.length;

  /// How many times the isolate was started (tests).
  static int spawns = 0;

  /// [timeout] is how long the caller waits for the whole run. The worker bounds the channel open and the read at [timeout] - 2 s
  /// (at most [runLimit]), so a silent socket is pinged and dropped (a dead socket stalled a sync cycle 90 s; a 1 MB cycle takes about 2 s). A grown read (one huge line) asks for longer, so a slow link does not retry it for ever.
  Future<Uint8List> run(String script, {Duration timeout = const Duration(seconds: 30)}) async {
    await _ready();
    final id = _id++, done = _runs[id] = Completer<Uint8List>();
    _to!.send(['run', id, script, timeout.inMilliseconds - 2000]);
    return done.future.timeout(timeout, onTimeout: () {
      _runs.remove(id); // this run only: the worker keeps its tails
      throw TimeoutException('sync on ${host.name}');
    }).whenComplete(() {
      _runs.remove(id);
      _later();
    });
  }

  /// Follows [path] on the worker's connection, sending its messages to [out]. Returns the job's id for [stop].
  Future<int> tail(SendPort out, String path, int offset, bool resuming, int historyBytes) async {
    await _ready();
    final id = _id++;
    _tails[id] = out;
    _idle?.cancel();
    _to!.send(['tail', id, out, path, offset, resuming, historyBytes]);
    return id;
  }

  void stop(int id) {
    if (_tails.remove(id) == null) return;
    _to?.send(['stop', id]);
    _later();
  }

  Future<void> _ready() async {
    _idle?.cancel();
    try {
      await (_starting ??= _start());
    } catch (_) {
      close(); // drop the failed start so the next job spawns again
      rethrow;
    }
  }

  void _later() {
    _idle?.cancel();
    if (jobs == 0) _idle = Timer(idleAfter, close);
  }

  Future<void> _start() async {
    final from = _from = ReceivePort();
    final ready = Completer<SendPort>();
    from.listen((m) {
      if (m is SendPort) return ready.complete(m);
      if (m == null) return _died(); // the isolate exited
      final (id, result) = m as (int, Object);
      final c = _runs.remove(id);
      if (c == null) return;
      if (result is TransferableTypedData) {
        c.complete(result.materialize().asUint8List());
      } else {
        c.completeError(result is String ? StateError(result) : result);
      }
    });
    spawns++;
    _isolate = await spawn(this, from.sendPort);
    _to = await ready.future;
  }

  /// The isolate is gone without being closed: its tails end (they reconnect), its runs fail.
  void _died() {
    if (_to == null) return;
    close();
  }

  void close() {
    _idle?.cancel();
    _to?.send(null);
    _isolate?.kill();
    _from?.close();
    _isolate = _to = _from = _starting = null;
    for (final c in _runs.values) {
      c.completeError(StateError('sync worker closed'));
    }
    _runs.clear();
    for (final out in _tails.values) {
      out.send(null); // ended: the tail reconnects
    }
    _tails.clear();
    if (_all[host.id] == this) _all.remove(host.id);
  }
}

/// Opens the worker's SSH connections; tests swap in fakes (the worker's loop runs in the test's isolate there).
@visibleForTesting
Future<dynamic> Function(Host host)? debugClientFor;

/// Channels one connection carries at once: sshd's MaxSessions is 10 by default, and a tail's `wc` or a sync rides a channel
/// beside the long ones.
const maxChannels = 8;

/// How long the worker waits for a sync's output before giving up on that run alone (it closes that run's channel then).
Duration runLimit = const Duration(seconds: 80);

class _Conn {
  _Conn(this.client);
  final dynamic client;
  int channels = 0;
  bool get dead => client.isClosed as bool;
}

/// The worker's connections: a job takes a channel on one with room, and a new connection opens past [maxChannels] (like
/// [SshPool.maxLeases]); a connection that died is dropped, and only then.
class _Conns {
  _Conns(this.host);
  final Host host;
  final list = <_Conn>[];
  Future<void>? _opening;

  Future<_Conn> take() async {
    while (true) {
      list.removeWhere((c) => c.dead);
      final room = list.where((c) => c.channels < maxChannels).firstOrNull;
      if (room != null) {
        room.channels++;
        return room;
      }
      // One new connection at a time: jobs arriving together wait for it and then share its room.
      await (_opening ??= _open().whenComplete(() => _opening = null));
    }
  }

  Future<void> _open() async {
    final c = await (debugClientFor?.call(host) ?? sshConnect(host, pin: false));
    list.add(_Conn(c));
  }

  void give(_Conn c) {
    if (c.channels > 0) c.channels--;
  }

  /// A call on [c] failed: drop it when the link is really gone (closed, or not answering a ping), or when a channel open was
  /// refused ([error] an SSHChannelOpenError: no ping, which needs no channel, so a connection whose channels all leaked would
  /// answer it and be kept for good). Any other failure keeps it, so one run's failure does not end every tail on it.
  Future<void> failed(_Conn c, [Object? error]) async {
    var alive = !c.dead && error is! SSHChannelOpenError;
    if (alive) {
      try {
        await (c.client.ping() as Future<dynamic>).timeout(const Duration(seconds: 3));
      } catch (_) {
        alive = false;
      }
    }
    if (!alive) {
      list.remove(c);
      c.client.close();
    }
  }

  void closeAll() {
    for (final c in list) {
      c.client.close();
    }
    list.clear();
  }
}

/// The worker isolate: the connections, shared by every job.
Future<void> hostWorkerMain((SendPort, Host, SendPort?) args) async {
  final (out, host, gate) = args;
  useSshGate(gate);
  final inbox = ReceivePort();
  out.send(inbox.sendPort);
  final conns = _Conns(host);
  final sessions = <int, dynamic>{};
  final stopped = <int>{};
  await for (final m in inbox) {
    if (m == null) {
      conns.closeAll();
      inbox.close();
      break;
    }
    final msg = m as List;
    switch (msg[0]) {
      case 'run':
        unawaited(_runJob(out, conns, msg[1] as int, msg[2] as String, msg.length > 3 && (msg[3] as int) < runLimit.inMilliseconds ? Duration(milliseconds: msg[3] as int) : runLimit));
      case 'tail':
        unawaited(_tailJob(msg[2] as SendPort, conns, sessions, stopped, msg[1] as int, msg[3] as String, msg[4] as int, msg[5] as bool, msg[6] as int));
      case 'stop':
        final id = msg[1] as int;
        final session = sessions.remove(id);
        if (session != null) {
          session.close();
        } else {
          stopped.add(id); // still connecting: its job closes the channel as soon as it has one
        }
    }
  }
}

Future<void> _runJob(SendPort out, _Conns conns, int id, String script, Duration limit) async {
  _Conn? c;
  dynamic session;
  try {
    c = await conns.take();
    // Bound the open too: on a socket gone silent it never answers, and without this failed() never pings and drops it.
    session = await (c.client.execute(diesWithChannel(script)) as Future<dynamic>).timeout(limit);
    unawaited((session.stderr as Stream<dynamic>).drain<void>());
    final all = BytesBuilder(copy: false);
    await (session.stdout as Stream<List<int>>).forEach(all.add).timeout(limit);
    out.send((id, TransferableTypedData.fromList([all.takeBytes()])));
  } catch (e) {
    out.send((id, e is HostKeyChangedException ? e : '$e'));
    if (c != null) unawaited(conns.failed(c, e));
  } finally {
    // The slot comes back only once the channel is shut: a run that outlived its limit would otherwise leave its channel open
    // on sshd (MaxSessions 10) while the worker counted it free, and the next jobs would fail to open theirs.
    session?.close();
    if (c != null) conns.give(c);
  }
}

/// The SSH side of [SessionLogTail] for one log: sends where the read starts as `(offset, restarted, end)` (end: the log's size
/// then, if measured), `true` once it's streaming, then the bytes; a String on failure; `null` when it ended. Hosts reach here
/// already pinned, since the chat found the log over SSH first, and a pin here wouldn't be saved.
Future<void> _tailJob(SendPort job, _Conns conns, Map<int, dynamic> sessions, Set<int> stopped, int id, String path, int from,
    bool resuming, int historyBytes) async {
  var offset = from;
  _Conn? c;
  try {
    c = await conns.take();
    if (stopped.contains(id)) return;
    final client = c.client;
    if (offset < 0 || resuming) {
      final got = (await client.run('wc -c < ${shQuote(path)}', stderr: false)) as Uint8List;
      final measured = int.tryParse(utf8.decode(got, allowMalformed: true).trim());
      // Unmeasured isn't shorter: stay put and let tail -F wait for the file.
      final restarted = !resuming || (measured != null && measured < offset);
      if (restarted) {
        final size = measured ?? 0;
        offset = size > historyBytes ? size - historyBytes : 0;
      }
      job.send((offset, restarted, measured));
    }
    if (stopped.contains(id)) return;
    // tail -F never reads stdin and has no tty to hang up, so a dropped channel left it running
    // forever on a quiet log. sshd closes stdin when the channel goes: kill tail then.
    final session = await client.execute('exec 3<&0; tail -c +${offset + 1} -F -- ${shQuote(path)} & t=\$!; '
        '{ cat <&3 >/dev/null; kill \$t; } >/dev/null 2>&1 & wait \$t');
    if (stopped.contains(id)) {
      session.close(); // stopped while the channel was opening
      return;
    }
    sessions[id] = session;
    job.send(true);
    await session.stdout.forEach(job.send);
  } catch (e) {
    job.send('$e');
    if (c != null) unawaited(conns.failed(c, e));
  } finally {
    sessions.remove(id);
    stopped.remove(id);
    if (c != null) conns.give(c);
    job.send(null);
  }
}
