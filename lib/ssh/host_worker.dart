import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import '../data/projects.dart' show shQuote;
import '../models.dart';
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

  Future<Uint8List> run(String script) async {
    await _ready();
    final id = _id++, done = _runs[id] = Completer<Uint8List>();
    _to!.send(['run', id, script]);
    return done.future.timeout(const Duration(seconds: 90), onTimeout: () {
      _runs.remove(id);
      close();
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

/// The worker isolate: one SSH connection, shared by every job.
Future<void> hostWorkerMain((SendPort, Host, SendPort?) args) async {
  final (out, host, gate) = args;
  useSshGate(gate);
  final inbox = ReceivePort();
  out.send(inbox.sendPort);
  Future<dynamic>? connecting;
  dynamic client;
  // One connect at a time: twenty jobs arriving together share it.
  Future<dynamic> connected() {
    if (client != null && !(client.isClosed as bool)) return Future.value(client);
    return connecting ??= sshConnect(host, pin: false).then((c) => client = c).whenComplete(() => connecting = null);
  }

  void dropClient() {
    client?.close();
    client = null;
  }

  final sessions = <int, dynamic>{};
  await for (final m in inbox) {
    if (m == null) {
      dropClient();
      inbox.close();
      break;
    }
    final msg = m as List;
    switch (msg[0]) {
      case 'run':
        unawaited(_runJob(out, host, connected, dropClient, msg[1] as int, msg[2] as String));
      case 'tail':
        unawaited(_tailJob(msg[2] as SendPort, connected, sessions, msg[1] as int, msg[3] as String, msg[4] as int, msg[5] as bool, msg[6] as int));
      case 'stop':
        sessions.remove(msg[1])?.close();
    }
  }
}

Future<void> _runJob(SendPort out, Host host, Future<dynamic> Function() connected, void Function() dropClient, int id, String script) async {
  try {
    final bytes = (await (await connected()).run(script, stderr: false)) as Uint8List;
    out.send((id, TransferableTypedData.fromList([bytes])));
  } catch (e) {
    dropClient();
    out.send((id, e is HostKeyChangedException ? e : '$e'));
  }
}

/// The SSH side of [SessionLogTail] for one log: sends where the read starts as `(offset, restarted, end)` (end: the log's size
/// then, if measured), `true` once it's streaming, then the bytes; a String on failure; `null` when it ended. Hosts reach here
/// already pinned, since the chat found the log over SSH first, and a pin here wouldn't be saved.
Future<void> _tailJob(SendPort job, Future<dynamic> Function() connected, Map<int, dynamic> sessions, int id, String path, int from,
    bool resuming, int historyBytes) async {
  var offset = from;
  try {
    final client = await connected();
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
    // tail -F never reads stdin and has no tty to hang up, so a dropped channel left it running
    // forever on a quiet log. sshd closes stdin when the channel goes: kill tail then.
    final session = await client.execute('exec 3<&0; tail -c +${offset + 1} -F -- ${shQuote(path)} & t=\$!; '
        '{ cat <&3 >/dev/null; kill \$t; } >/dev/null 2>&1 & wait \$t');
    sessions[id] = session;
    job.send(true);
    await session.stdout.forEach(job.send);
  } catch (e) {
    job.send('$e');
  } finally {
    sessions.remove(id);
    job.send(null);
  }
}
