import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' show Random;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../data/projects.dart';
import '../models.dart';
import '../ssh/host_worker.dart';
import '../ssh/ssh_exec.dart';
import '../ssh/ssh_log.dart';
import 'transcript.dart';

/// Claude Code names a project folder after its cwd with every character
/// that isn't a letter or digit turned into `-` (`/Users/me/my.app` →
/// `-Users-me-my-app`). Older versions only replaced `/`, so both are tried.
List<String> claudeProjectSlugs(String cwd) {
  final all = cwd.replaceAll(RegExp(r'[^A-Za-z0-9]'), '-');
  final slashes = cwd.replaceAll('/', '-');
  return {all, slashes}.toList();
}

/// The shell script that prints the seat's log path, best match first:
/// the daemon's transcript path, then `<resumeToken>.jsonl` in any project
/// folder (exact even when seats share a cwd), then the newest log in the
/// cwd's project folder. [exactOnly] skips that last guess: a session that
/// hasn't written its log yet must not borrow its neighbour's.
String locateLogScript(Seat seat, {bool exactOnly = false}) {
  final b = StringBuffer('base="\${CLAUDE_CONFIG_DIR:-\$HOME/.claude}/projects"; ');
  final tp = seat.transcriptPath;
  if (tp != null) b.write('[ -f ${shQuote(tp)} ] && { printf "%s\\n" ${shQuote(tp)}; exit 0; }; ');
  final token = seat.resumeToken;
  if (token != null && RegExp(r'^[A-Za-z0-9-]+$').hasMatch(token)) {
    b.write('for f in "\$base"/*/$token.jsonl; do [ -f "\$f" ] && { printf "%s\\n" "\$f"; exit 0; }; done; ');
  }
  final cwd = seat.cwd;
  if (cwd != null && !exactOnly) {
    for (final slug in claudeProjectSlugs(cwd)) {
      b.write('f=\$(ls -t "\$base"/${shQuote(slug)}/*.jsonl 2>/dev/null | head -n 1); '
          '[ -n "\$f" ] && { printf "%s\\n" "\$f"; exit 0; }; ');
    }
  }
  b.write('exit 0');
  return b.toString();
}

/// Follows one JSONL file over SSH: reads the recent tail, then keeps
/// `tail -F` open. If the connection drops it reconnects and resumes from
/// the last byte it saw, so nothing is read twice.
class SessionLogTail {
  SessionLogTail(this.host, this.path, {this.historyBytes = 25 * 1024 * 1024});

  /// How the chat opens a log. Tests swap in a tail that replays lines.
  @visibleForTesting
  static SessionLogTail Function(Host host, String path) factory = SessionLogTail.new;

  /// A tail for [path] made by [factory].
  static SessionLogTail create(Host host, String path, {int? historyBytes}) {
    final tail = factory(host, path);
    if (historyBytes != null) tail.historyBytes = historyBytes;
    return tail;
  }

  /// Emits a status line (for fakes that don't connect).
  @protected
  void reportStatus(String s) {
    if (s == 'live') _live = true;
    _status.add(s);
  }

  final Host host;
  final String path;

  /// How much of an existing log to read on open (a long session can run
  /// to tens of MB; older turns aren't loaded).
  int historyBytes;

  /// Called when the read starts at a measured place: where it starts and where the log ends.
  void Function(int from, int end)? onMeasured;

  final _lines = StreamController<String>.broadcast();
  final _status = StreamController<String>.broadcast();
  Stream<String> get lines => _lines.stream;

  /// "live", "reconnecting…", or an error, for the subtitle.
  Stream<String> get status => _status.stream;

  /// True when the first lines of the file were skipped.
  bool truncated = false;

  /// Called when the log turns out shorter than where [resumeFrom] pointed:
  /// it was rewritten, so everything read before is stale.
  VoidCallback? onRewound;

  int _offset = -1;
  bool _resuming = false;

  /// Where the log ended when the read began (null: not measured, as in a fake).
  int? _end;
  bool _live = false;

  /// The read has reached the end the log had when it opened: what the chat shows is current.
  bool get caughtUp => _live && committedOffset >= (_end ?? 0);

  /// Every byte the log had at the open has arrived, a last line without its newline included. 'live' alone comes before
  /// any of them.
  bool get readToEnd => _live && _offset >= (_end ?? 0);
  Isolate? _worker;
  void Function()? _stopJob;
  ReceivePort? _port;

  /// Finishes the SSH tab's entry for this read. The tab's log lives on this
  /// isolate, so the worker can't record it.
  Completer<void>? _opening;
  final _partial = BytesBuilder(copy: false);
  bool _dropFirstLine = false;
  bool _closed = false;
  int _failures = 0;

  /// Continue a log already read up to [offset]. Call before [start].
  void resumeFrom(int offset, {required bool truncated}) {
    _offset = offset;
    this.truncated = truncated;
  }

  /// The log byte after the last whole line emitted.
  int get committedOffset => _offset - _partial.length;

  /// Reads the log on the computer's background isolate ([HostWorker]): dartssh2 decrypts in Dart, which on the UI isolate
  /// freezes the app. Every open chat shares that isolate and its connection.
  Future<void> start() async {
    final port = _port = ReceivePort();
    _resuming = _offset >= 0;
    final opening = _opening = Completer<void>();
    unawaited(SshLog.instance
        .track(host, 'tail -F -- ${shQuote(path)}', () => opening.future, show: (_) => '<stream>')
        .catchError((Object _) {}));
    port.listen((m) => _onWorker(port, m));
    try {
      if (host.isLocal) {
        final worker = await Isolate.spawn(
          _tailLocalWorker,
          (port.sendPort, path, _offset, _resuming, historyBytes),
          onExit: port.sendPort,
        );
        if (_port == port) {
          _worker = worker;
        } else {
          worker.kill(priority: Isolate.immediate);
        }
      } else {
        // One connection per computer for every chat's tail (see HostWorker).
        final hw = HostWorker.of(host);
        final id = await hw.tail(port.sendPort, LogFollow(path, _offset, historyBytes: historyBytes));
        if (_port == port) {
          _stopJob = () => hw.stop(id);
        } else {
          hw.stop(id);
        }
      }
    } catch (e) {
      if (_port != port) return;
      _status.add('$e');
      _retry();
    }
  }

  /// A read this big (a chat's whole history on first open) is split and decoded on another isolate; the live tail's small
  /// chunks stay here. Anything that arrives meanwhile waits its turn, so lines and the 'live' mark keep their order.
  static const _bulkBytes = 256 * 1024;
  Future<void>? _busy;

  void _onWorker(ReceivePort port, Object? m) {
    if (_port != port) return;
    final bulk = m is Uint8List && m.length >= _bulkBytes;
    final busy = _busy;
    if (busy == null && !bulk) return _handle(port, m);
    late final Future<void> mine;
    mine = (busy ?? Future<void>.value()).then((_) async {
      if (_port != port) return;
      if (bulk) {
        await _onBulk(port, m);
      } else {
        _handle(port, m);
      }
    }).whenComplete(() {
      if (identical(_busy, mine)) _busy = null;
    });
    _busy = mine;
  }

  /// Runs [splitLogChunk] on another isolate; tests swap it.
  @visibleForTesting
  static Future<(List<String>, Uint8List, bool)> Function(Uint8List, Uint8List, bool) bulkSplit =
      (carry, bytes, drop) => Isolate.run(() => splitLogChunk(carry, bytes, drop));

  Future<void> _onBulk(ReceivePort port, Uint8List bytes) async {
    final carry = _partial.toBytes(), drop = _dropFirstLine;
    final (List<String>, Uint8List, bool) r;
    try {
      r = await bulkSplit(carry, bytes, drop);
    } catch (_) {
      // No isolate to spare (spawn refused, out of memory): the same split here, slow but whole, so nothing behind it is lost.
      if (_port == port) _onBytes(bytes);
      return;
    }
    if (_port != port) return;
    _offset += bytes.length;
    _partial.clear();
    if (r.$2.isNotEmpty) _partial.add(r.$2);
    _dropFirstLine = r.$3;
    for (final l in r.$1) {
      _lines.add(l);
    }
  }

  void _handle(ReceivePort port, Object? m) {
    switch (m) {
      case Uint8List bytes:
        _onBytes(bytes);
      case (int from, bool restarted, int? end):
        _end = end ?? from;
        if (restarted) {
          if (_resuming) onRewound?.call();
          _offset = from;
          truncated = from > 0;
          _dropFirstLine = truncated;
          onMeasured?.call(from, _end!);
        }
      case true:
        _finishOpening();
        if (_live) return; // sent for the history and again for what follows it
        _liveSince = DateTime.now();
        reportStatus('live');
      case null: // the read ended: the connection dropped, or the worker did
        _retry();
      default:
        _finishOpening('$m');
        _status.add('$m');
    }
  }

  DateTime? _liveSince;
  Timer? _retrying;

  /// Feeds raw bytes as if they came from `tail` (tests only).
  @visibleForTesting
  void feed(Uint8List bytes, {bool dropFirstLine = false}) {
    if (_offset < 0) _offset = 0;
    if (dropFirstLine) _dropFirstLine = true;
    _onBytes(bytes);
  }

  @visibleForTesting
  int get offset => _offset;

  /// [carry] (the half line kept from the last read) and [bytes], as whole lines, the half line left, and whether the first
  /// line is still to be dropped. Top level work for another isolate.
  @visibleForTesting
  static (List<String>, Uint8List, bool) splitLogChunk(Uint8List carry, Uint8List bytes, bool dropFirst) {
    final all = carry.isEmpty ? bytes : (BytesBuilder(copy: false)..add(carry)..add(bytes)).takeBytes();
    final lines = <String>[];
    var start = 0;
    for (var i = all.indexOf(0x0a); i >= 0; i = all.indexOf(0x0a, start)) {
      final line = utf8.decode(Uint8List.sublistView(all, start, i), allowMalformed: true);
      start = i + 1;
      if (dropFirst) {
        dropFirst = false;
        continue;
      }
      lines.add(line);
    }
    return (lines, Uint8List.fromList(Uint8List.sublistView(all, start)), dropFirst);
  }

  void _onBytes(Uint8List bytes) {
    _offset += bytes.length;
    var start = 0;
    for (var i = bytes.indexOf(0x0a); i >= 0; i = bytes.indexOf(0x0a, start)) {
      _partial.add(Uint8List.sublistView(bytes, start, i));
      final line = utf8.decode(_partial.takeBytes(), allowMalformed: true);
      start = i + 1;
      if (_dropFirstLine) {
        _dropFirstLine = false;
        continue;
      }
      _lines.add(line);
    }
    if (start < bytes.length) _partial.add(Uint8List.sublistView(bytes, start));
  }

  void _retry() {
    _teardown();
    if (_closed) return;
    _live = false;
    // A link that held for a while and then dropped is tried again at once; one that keeps dropping, or never opened, waits longer
    // each time.
    final held = _liveSince != null && DateTime.now().difference(_liveSince!) > const Duration(seconds: 10);
    _liveSince = null;
    if (held) _failures = 0;
    // A half line in the buffer will be re-read from the offset.
    _offset -= _partial.length;
    _partial.clear();
    _status.add('reconnecting…');
    final secs = held ? 0.3 : (_failures > 4 ? 30 : 2 << _failures);
    _failures++;
    // Jitter: the chats of one team all lost their link together and would all come back together.
    final wait = Duration(milliseconds: (secs * 1000).round() + Random().nextInt((secs * 500).round()));
    _retrying = Timer(wait, () {
      _retrying = null;
      unawaited(start());
    });
  }

  /// Back after time away: the connection may have died without a word while the log grew. Reads on from the last whole
  /// line and measures the end again, so [caughtUp] waits for what was written meanwhile.
  void reopen() {
    _live = false;
    if (_closed) return;
    final waiting = _retrying != null; // for its next try: now is a better time
    if (_port == null && !waiting) return; // not open yet: that start measures
    _teardown();
    _offset -= _partial.length;
    _partial.clear();
    unawaited(start());
  }

  void _finishOpening([String? error]) {
    final opening = _opening;
    _opening = null;
    if (opening == null || opening.isCompleted) return;
    error == null ? opening.complete() : opening.completeError(error);
  }

  void _teardown() {
    _finishOpening();
    _retrying?.cancel();
    _retrying = null;
    _worker?.kill(priority: Isolate.immediate);
    _worker = null;
    _stopJob?.call();
    _stopJob = null;
    _port?.close();
    _port = null;
  }

  Future<void> close() async {
    _closed = true;
    _teardown();
    await _lines.close();
    await _status.close();
  }
}

/// A tail of a log on this machine (see [_tailLocal]), on its own isolate.
Future<void> _tailLocalWorker((SendPort, String, int, bool, int) args) async {
  final (out, path, offset, resuming, historyBytes) = args;
  return _tailLocal(out, path, offset, resuming, historyBytes);
}

/// The tail of a log on this machine: polls the file in Dart, so killing the
/// isolate stops it (a `tail` child would outlive it).
Future<void> _tailLocal(SendPort out, String path, int offset, bool resuming, int historyBytes) async {
  final f = File(path);
  try {
    if (offset < 0 || resuming) {
      final measured = f.existsSync() ? f.lengthSync() : null;
      final restarted = !resuming || (measured != null && measured < offset);
      if (restarted) {
        final size = measured ?? 0;
        offset = size > historyBytes ? size - historyBytes : 0;
      }
      out.send((offset, restarted, measured));
    }
    out.send(true);
    while (true) {
      final len = f.existsSync() ? f.lengthSync() : 0;
      if (len > offset) {
        final raf = f.openSync()..setPositionSync(offset);
        out.send(raf.readSync(len - offset));
        raf.closeSync();
        offset = len;
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
  } catch (e) {
    out.send('$e');
  }
}

/// The whole of a tool call the cache cut short, read back from the log.
Future<ToolCall?> fetchToolCall(Host host, String path, String id) async {
  return SshExec.use(host, (ssh) async {
    final lines = await ssh.run('grep -F -- ${shQuote(id)} ${shQuote(path)}');
    final t = ChatTranscript()..addAll(const LineSplitter().convert(lines));
    return t.items.whereType<ToolCall>().where((c) => c.id == id).firstOrNull;
  });
}

/// Finds [seat]'s Claude Code log on the host, or null.
Future<String?> locateSessionLog(Host host, Seat seat, {bool exactOnly = false}) async {
  return SshExec.use(host, (ssh) async {
    final out = (await ssh.run(locateLogScript(seat, exactOnly: exactOnly))).trim();
    return out.isEmpty ? null : out.split('\n').first;
  });
}
