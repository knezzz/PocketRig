import 'dart:async';
import 'dart:convert';
import 'dart:io';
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
/// A tail's messages go straight to the port the tail gave: `(offset, restarted, end)`, `true` once streaming (again after the
/// history), the bytes, a String on failure, and `null` when it ended.
class HostWorker {
  HostWorker._(this.host, this.key);
  final Host host;
  final String key;

  static final _all = <String, HostWorker>{};

  /// Changes with the host's connection settings and its pinned key: the worker connects with a copy.
  static String keyOf(Host h) => '${SshPool.keyOf(h)}|${h.keyPassphrase.hashCode}|${h.hostKeyFingerprint}';

  /// The worker for [host]; one whose host was edited is replaced (it connects with the new settings).
  static HostWorker of(Host host) {
    final k = keyOf(host);
    final old = _all[host.id];
    if (old != null && old.key == k) return old;
    old?.close();
    return _all[host.id] = HostWorker._(host, k);
  }

  static const idleAfter = Duration(minutes: 2);

  /// Starts the worker isolate (one job's stray error must not take every open chat with it: not fatal); tests swap in one that runs [hostWorkerMain] in place.
  static Future<Isolate?> Function(HostWorker w, SendPort from) spawn = (w, from) =>
      Isolate.spawn(hostWorkerMain, (from, w.host, w.host.isLocal ? null : sshGatePort), onExit: from, errorsAreFatal: false);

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

  /// Runs [script] on the computer and returns its stdout. [zip]: worth compressing on the way (a log's backlog).
  /// [timeout] is how long the caller waits for the whole run. The worker bounds the channel open and the read at [timeout] - 2 s
  /// (at most [runLimit]), so a silent socket is pinged and dropped (a dead socket stalled a sync cycle 90 s; a 1 MB cycle takes about 2 s). A grown read (one huge line) asks for longer, so a slow link does not retry it for ever.
  Future<Uint8List> run(String script, {bool zip = false, Duration timeout = const Duration(seconds: 30)}) async {
    await _ready();
    final id = _id++, done = _runs[id] = Completer<Uint8List>();
    _to!.send(['run', id, script, timeout.inMilliseconds - 2000, zip]);
    return done.future.timeout(timeout, onTimeout: () {
      _runs.remove(id); // this run only: the worker keeps its tails
      throw TimeoutException('sync on ${host.name}');
    }).whenComplete(() {
      _runs.remove(id);
      _later();
    });
  }

  /// Follows [log] on the worker's connection, sending its messages to [out]. Returns the job's id for [stop].
  Future<int> tail(SendPort out, LogFollow log) async {
    await _ready();
    final id = _id++;
    _tails[id] = out;
    _idle?.cancel();
    _to!.send(['tail', id, out, log]);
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

  /// Less once its sshd refused a channel beside others (a low MaxSessions).
  int room = maxChannels;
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
      final room = list.where((c) => c.channels < c.room).firstOrNull;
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
  /// refused with no other job on it ([error] an SSHChannelOpenError: no ping, which needs no channel, so a connection whose
  /// channels all leaked would answer it and be kept for good). Refused beside others it is only full. Any other failure keeps
  /// it, so one run's failure does not end every tail on it.
  Future<void> failed(_Conn c, [Object? error]) async {
    var alive = !c.dead;
    if (alive && error is SSHChannelOpenError) {
      if (c.channels > 1) {
        c.room = c.channels - 1;
        return;
      }
      alive = false;
    }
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

  /// Takes a channel's place and opens [command] on it; refused beside other jobs, on another connection. [limit] bounds the
  /// open: on a socket gone silent it never answers, and without this [failed] never pings and drops it.
  Future<(_Conn, dynamic)> open(String command, {Duration? limit}) async {
    while (true) {
      final c = await take();
      try {
        final opening = c.client.execute(command) as Future<dynamic>;
        if (limit == null) return (c, await opening);
        return (c, await opening.timeout(limit, onTimeout: () {
          opening.then((s) => s.close(), onError: (Object _) {}); // it may still open: nobody would close it
          throw TimeoutException('No answer from ${host.name}', limit);
        }));
      } catch (e) {
        final full = e is SSHChannelOpenError && c.channels > 1;
        unawaited(failed(c, e)); // before give: it counts this job
        give(c);
        if (!full) rethrow;
      }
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
        final asked = Duration(milliseconds: msg[3] as int);
        unawaited(_runJob(out, conns, msg[1] as int, msg[2] as String, asked < runLimit ? asked : runLimit, msg[4] as bool));
      case 'tail':
        unawaited(_tailJob(msg[2] as SendPort, conns, sessions, stopped, msg[1] as int, msg[3] as LogFollow));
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

/// A log to follow: from byte [offset], where an earlier read ended (a log now shorter than that was rewritten, and is read
/// anew), or with -1 its last [historyBytes].
///
/// Sends `(offset, restarted, end)`, where the read starts and the log's size then (null: not found yet), `true` once it is
/// streaming, then the bytes.
class LogFollow {
  const LogFollow(this.path, this.offset, {required this.historyBytes});
  final String path;
  final int offset;
  final int historyBytes;

  (int, bool) start(int? size) {
    // Unmeasured isn't shorter: stay put and let tail -F wait for the file.
    final restarted = offset < 0 || (size != null && size < offset);
    if (!restarted) return (offset, false);
    final s = size ?? 0;
    return (s > historyBytes ? s - historyBytes : 0, true);
  }

  /// Prints the log's size, then everything from [start] up to that size, gzipped: a transcript shrinks to about a half or
  /// less, and that is what crosses the network and is decrypted. One command, so the history is there after
  /// one round of requests. The arithmetic is [start]'s.
  String get historyScript {
    final p = shQuote(path);
    return 's=\$(wc -c < $p 2>/dev/null | tr -d " "); echo "\$s"; [ -n "\$s" ] || exit 0; o=$offset; '
        '${offset < 0 ? '' : '[ "\$s" -lt "\$o" ] && '}{ o=\$((s-$historyBytes)); [ "\$o" -lt 0 ] && o=0; }; '
        'n=\$((s-o)); [ "\$n" -gt 0 ] && tail -c +\$((o+1)) -- $p | head -c "\$n" | gzip -1c';
  }
}

/// [script]'s output through gzip, or as it is where there is no gzip ([_unzip] tells by the first bytes).
String _zipped(String script) =>
    'z() { if command -v gzip >/dev/null 2>&1; then gzip -1c; else cat; fi; }; ( $script ) | z';

Uint8List _unzip(Uint8List b) {
  if (b.length < 2 || b[0] != 0x1f || b[1] != 0x8b) return b;
  final all = gzip.decode(b);
  return all is Uint8List ? all : Uint8List.fromList(all);
}

Future<void> _runJob(SendPort out, _Conns conns, int id, String script, Duration limit, bool zip) async {
  _Conn? c;
  dynamic session;
  try {
    (c, session) = await conns.open(diesWithChannel(zip ? _zipped(script) : script), limit: limit);
    unawaited((session.stderr as Stream<dynamic>).drain<void>());
    final all = BytesBuilder(copy: false);
    await (session.stdout as Stream<List<int>>).forEach(all.add).timeout(limit);
    // dartssh2 ends a channel on a lost connection with what it had, not an error.
    if (c.dead) throw StateError('Lost the SSH connection to ${conns.host.name}');
    out.send((id, TransferableTypedData.fromList([zip ? _unzip(all.takeBytes()) : all.takeBytes()])));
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

/// The SSH side of [SessionLogTail] for one log: see [LogFollow]; then a String on failure, and `null` when it ended. The history
/// comes first, compressed, on a channel of its own; what is written after it follows on the next. Hosts reach here
/// already pinned, since the chat found the log over SSH first, and a pin here wouldn't be saved.
Future<void> _tailJob(SendPort job, _Conns conns, Map<int, dynamic> sessions, Set<int> stopped, int id, LogFollow log) async {
  _Conn? c;
  try {
    final dynamic history;
    (c, history) = await conns.open(diesWithChannel(log.historyScript));
    if (stopped.contains(id)) {
      history.close(); // stopped while it connected
      return;
    }
    sessions[id] = history;
    unawaited((history.stderr as Stream<dynamic>).drain<void>());
    var at = await _history(history, log, job.send);
    if (!sessions.containsKey(id)) return; // stopped meanwhile
    sessions.remove(id);
    if (c.dead) throw StateError('Lost the SSH connection to ${conns.host.name}');
    if (at < 0) {
      final (from, restarted) = log.start(null);
      job.send((at = from, restarted, null));
    }
    // tail -F never reads stdin and has no tty to hang up, so a dropped channel left it running
    // forever on a quiet log. sshd closes stdin when the channel goes: kill tail then.
    final session = await c.client.execute('exec 3<&0; tail -c +${at + 1} -F -- ${shQuote(log.path)} & t=\$!; '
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

/// Sends what [LogFollow.historyScript] prints on [session]: where the read starts, `true`, and the bytes unzipped. Returns the
/// offset after the last byte sent, or -1 when the log has no size yet.
Future<int> _history(dynamic session, LogFollow log, void Function(Object) send) async {
  var at = -1;
  final sizeLine = BytesBuilder(copy: false);
  final unzip = gzip.decoder.startChunkedConversion(_Emit((bytes) {
    at += bytes.length;
    send(bytes);
  }));
  try {
    await for (var chunk in session.stdout as Stream<Uint8List>) {
      if (at < 0) {
        final nl = chunk.indexOf(10);
        sizeLine.add(nl < 0 ? chunk : Uint8List.sublistView(chunk, 0, nl));
        if (nl < 0) continue;
        final size = int.tryParse(ascii.decode(sizeLine.takeBytes(), allowInvalid: true).trim());
        final (from, restarted) = log.start(size);
        at = from;
        send((from, restarted, size));
        send(true);
        chunk = Uint8List.sublistView(chunk, nl + 1);
      }
      if (chunk.isNotEmpty) unzip.add(chunk);
    }
    if (at >= 0) unzip.close();
  } on FormatException {
    // Not gzip (none on the host, or cut off): the rest is read as it is, from the last byte that came.
    session.close();
  }
  return at;
}

class _Emit extends ByteConversionSink {
  _Emit(this._to);
  final void Function(Uint8List) _to;
  @override
  void add(List<int> chunk) {
    if (chunk.isNotEmpty) _to(chunk is Uint8List ? chunk : Uint8List.fromList(chunk));
  }

  @override
  void close() {}
}
