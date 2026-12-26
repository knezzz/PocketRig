import 'dart:async';
import 'dart:convert';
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
  static SessionLogTail create(Host host, String path) => factory(host, path);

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
  final int historyBytes;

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
  WorkerTask? _task;
  int _read = 0; // counts reads: a message from an earlier one is ignored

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
    final read = ++_read;
    _resuming = _offset >= 0;
    final opening = _opening = Completer<void>();
    unawaited(SshLog.instance
        .track(host, 'tail -F -- ${shQuote(path)}', () => opening.future, show: (_) => '<stream>')
        .catchError((Object _) {}));
    _task = HostWorker.of(host).follow(
        LogFollow(path, _offset, historyBytes: historyBytes), (m) {
      if (read == _read) _onWorker(m);
    });
  }

  void _onWorker(Object? m) {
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

  void _onBytes(Uint8List bytes) {
    _offset += bytes.length;
    var start = 0;
    for (var i = 0; i < bytes.length; i++) {
      if (bytes[i] != 0x0a) continue;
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
    if (_task == null && !waiting) return; // not open yet: that start measures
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
    _read++;
    _retrying?.cancel();
    _retrying = null;
    _task?.close();
    _task = null;
  }

  Future<void> close() async {
    _closed = true;
    _teardown();
    await _lines.close();
    await _status.close();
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
