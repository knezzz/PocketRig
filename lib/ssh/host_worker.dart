import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

import '../data/projects.dart' show shQuote;
import '../models.dart';
import 'host_keys.dart';
import 'ssh_exec.dart';

/// One background isolate per computer for everything that reads a lot over SSH: every open chat's followed log and
/// ChatSync. dartssh2 decrypts in Dart, which on the UI isolate drops frames. They share one connection there (a pool of its
/// own), so opening a chat, or the tenth, or going back to one, costs no TCP connect, key exchange or login.
class HostWorker {
  HostWorker._(this.host, this._key);

  final Host host;
  final String _key;

  static final _all = <String, HostWorker>{};

  /// Changes with the host's connection settings and its pinned key: the worker connects with a copy.
  static String keyOf(Host h) => '${SshPool.keyOf(h)}|${h.keyPassphrase.hashCode}|${h.hostKeyFingerprint}';

  static HostWorker of(Host host) => _all.putIfAbsent(keyOf(host), () => HostWorker._(host, keyOf(host)));

  /// The isolate goes this long after its last task.
  static const idleAfter = Duration(minutes: 2);

  Future<SendPort>? _starting;
  Isolate? _isolate;
  final _from = ReceivePort();
  final _tasks = <int, void Function(Object?)>{};
  int _id = 0;
  Timer? _idle;
  bool _gone = false;

  /// Starts a task in the worker. [onMessage] gets what it sends, then null when it ends (or the worker does).
  WorkerTask _start(Object request, void Function(Object?) onMessage) {
    _idle?.cancel();
    final id = _id++;
    _tasks[id] = onMessage;
    (_starting ??= _spawn()).then((to) {
      if (_tasks.containsKey(id)) to.send((id, request));
    }, onError: (Object e) {
      _tasks[id]?.call('$e');
      _end(); // so the next task spawns again
    });
    return WorkerTask._(this, id);
  }

  Future<SendPort> _spawn() async {
    final ready = Completer<SendPort>();
    _from.listen((m) {
      switch (m) {
        case SendPort to:
          ready.complete(to);
        case (int id, final Object? payload):
          final task = _tasks[id];
          if (payload == null) _done(id);
          task?.call(payload);
        default: // the isolate exited
          if (!ready.isCompleted) ready.completeError(StateError('The SSH worker for ${host.name} stopped'));
          _end();
      }
    });
    // Not fatal: one task's stray error must not take every open chat's log with it.
    _isolate = await Isolate.spawn(_worker, (_from.sendPort, host, host.isLocal ? null : sshGatePort),
        onExit: _from.sendPort, errorsAreFatal: false);
    return ready.future;
  }

  void _done(int id) {
    _tasks.remove(id);
    if (_tasks.isEmpty && !_gone) _idle = Timer(idleAfter, _end);
  }

  void _end() {
    if (_gone) return;
    _gone = true;
    _idle?.cancel();
    if (_all[_key] == this) _all.remove(_key);
    _isolate?.kill(priority: Isolate.immediate);
    _from.close();
    final left = _tasks.values.toList();
    _tasks.clear();
    for (final t in left) {
      t(null);
    }
  }

  /// Follows the log at [path]: see [LogFollow]. A String is an error.
  WorkerTask follow(LogFollow log, void Function(Object?) onMessage) => _start(log, onMessage);

  /// Runs [script] in the host's shell and returns its stdout. [zip]: worth compressing (a log's backlog).
  Future<Uint8List> run(String script, {bool zip = false, Duration limit = const Duration(seconds: 90)}) {
    final done = Completer<Uint8List>();
    final task = _start(_Run(script, zip), (m) {
      if (done.isCompleted) return;
      switch (m) {
        case TransferableTypedData bytes:
          done.complete(bytes.materialize().asUint8List());
        case null:
          done.completeError(StateError('The SSH worker for ${host.name} stopped'));
        default:
          done.completeError(m is String ? StateError(m) : m);
      }
    });
    return done.future.timeout(limit, onTimeout: () {
      task.close();
      throw TimeoutException('SSH on ${host.name}', limit);
    });
  }
}

/// A task running in a [HostWorker].
class WorkerTask {
  WorkerTask._(this._worker, this._id);
  final HostWorker _worker;
  final int _id;

  /// Stops it; nothing more arrives.
  void close() {
    if (_worker._tasks.remove(_id) == null) return;
    _worker._starting?.then((to) => to.send((_id, null)), onError: (Object _) {});
    _worker._tasks[_id] = (_) {}; // keeps the worker until it says the task ended
  }
}

class _Run {
  const _Run(this.script, this.zip);
  final String script;
  final bool zip;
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

/// Ends [s] and what it runs. dartssh2's `close` only says no more input is coming and waits for the program to end, which
/// a followed log or an attached tmux never does: on a shared connection that would leave it running.
void endSession(SSHSession s) => s.channel.destroy();

/// Lets a task's owner stop it wherever it is.
class _Stop {
  bool stopped = false;
  void Function()? onStop;
  void call() {
    stopped = true;
    onStop?.call();
  }
}

Future<void> _worker((SendPort, Host, SendPort?) args) async {
  final (out, host, gate) = args;
  useSshGate(gate);
  final inbox = ReceivePort();
  out.send(inbox.sendPort);
  final pool = SshPool((h) => sshConnect(h, pin: false));
  final running = <int, _Stop>{};
  inbox.listen((m) async {
    final (id, request) = m as (int, Object?);
    if (request == null) {
      running[id]?.call();
      return;
    }
    final stop = running[id] = _Stop();
    void send(Object message) {
      if (!stop.stopped) out.send((id, message));
    }

    try {
      switch (request) {
        case LogFollow log:
          await (host.isLocal ? _followLocal(log, stop, send) : _follow(pool, host, log, stop, send));
        case _Run r:
          send(TransferableTypedData.fromList([await _run(pool, host, r, stop)]));
      }
    } catch (e) {
      send(e is HostKeyChangedException ? e : '$e');
    } finally {
      running.remove(id);
      out.send((id, null));
    }
  });
}

/// [script]'s output through gzip, or as it is where there is no gzip ([_unzip] tells by the first bytes).
String _zipped(String script) =>
    'z() { if command -v gzip >/dev/null 2>&1; then gzip -1c; else cat; fi; }; ( $script ) | z';

Uint8List _unzip(Uint8List b) {
  if (b.length < 2 || b[0] != 0x1f || b[1] != 0x8b) return b;
  final all = gzip.decode(b);
  return all is Uint8List ? all : Uint8List.fromList(all);
}

Future<Uint8List> _run(SshPool pool, Host host, _Run r, _Stop stop) async {
  if (host.isLocal) {
    final p = await Process.run('/bin/sh', ['-c', r.script], stdoutEncoding: null);
    return Uint8List.fromList(p.stdout as List<int>);
  }
  final (client, session) = await pool.openChannel(host, (c) => c.execute(r.zip ? _zipped(r.script) : r.script));
  stop.onStop = () => endSession(session);
  try {
    if (stop.stopped) endSession(session);
    unawaited(session.stderr.drain<void>().catchError((Object _) {}));
    final all = BytesBuilder(copy: false);
    await session.stdout.forEach(all.add);
    // dartssh2 ends a channel on a lost connection with what it had, not an error.
    if (client.isClosed) throw StateError('Lost the SSH connection to ${host.name}');
    return r.zip ? _unzip(all.takeBytes()) : all.takeBytes();
  } finally {
    pool.release(client);
  }
}

Future<void> _follow(SshPool pool, Host host, LogFollow log, _Stop stop, void Function(Object) send) async {
  SSHSession? open;
  stop.onStop = () {
    if (open case final s?) endSession(s);
  };
  final (client, history) = await pool.openChannel(host, (c) => c.execute(log.historyScript));
  open = history;
  try {
    if (stop.stopped) return endSession(history);
    unawaited(history.stderr.drain<void>().catchError((Object _) {}));
    var at = -1;
    final sizeLine = BytesBuilder(copy: false);
    final unzip = gzip.decoder.startChunkedConversion(_Emit((bytes) {
      at += bytes.length;
      send(bytes);
    }));
    try {
      await for (var chunk in history.stdout) {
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
      endSession(history);
    }
    if (stop.stopped) return;
    if (client.isClosed) throw StateError('Lost the SSH connection to ${host.name}');
    if (at < 0) {
      final (from, restarted) = log.start(null);
      at = from;
      send((from, restarted, null));
    }
    // tail -F never reads stdin and has no tty to hang up, so a dropped channel left it running
    // forever on a quiet log. sshd closes stdin when the channel goes: kill tail then.
    final live = open = await client.execute('exec 3<&0; tail -c +${at + 1} -F -- ${shQuote(log.path)} & t=\$!; '
        '{ cat <&3 >/dev/null; kill \$t; } >/dev/null 2>&1 & wait \$t');
    if (stop.stopped) return endSession(live);
    unawaited(live.stderr.drain<void>().catchError((Object _) {}));
    send(true);
    await live.stdout.forEach(send);
  } finally {
    pool.release(client);
  }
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

/// [_follow] on this machine: polls the file in Dart (a `tail` child would outlive a killed isolate).
Future<void> _followLocal(LogFollow log, _Stop stop, void Function(Object) send) async {
  final f = File(log.path);
  final size = f.existsSync() ? f.lengthSync() : null;
  var (at, restarted) = log.start(size);
  send((at, restarted, size));
  send(true);
  while (!stop.stopped) {
    final len = f.existsSync() ? f.lengthSync() : 0;
    if (len > at) {
      final raf = f.openSync()..setPositionSync(at);
      final got = raf.readSync(len - at);
      raf.closeSync();
      send(got);
      at += got.length;
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
  }
}
