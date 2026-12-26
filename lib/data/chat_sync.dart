import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:loggy/loggy.dart';

import '../chat/session_log.dart';
import '../models.dart';
import '../ssh/host_keys.dart';
import '../ssh/host_worker.dart';
import 'chat_cache.dart';
import 'projects.dart';

const _seedBytes = 1 << 20; // the last 1 MB of a log nobody has pulled yet
const _deltaBytes = 256 << 10; // new bytes per chat per cycle
const _cycleBytes = 1 << 20; // all chats together, per cycle
const _endMark = '@@end'; // closes every chunk, so a short read can't run into the next
const _maxGrow = 16 << 20; // a single log line this long is the limit

/// One chat in a sync cycle: where its log was last read to, if at all.
class SyncTarget {
  SyncTarget(this.seat, this.key, this.cursor, {this.cap = _deltaBytes});
  final Seat seat;
  final String key;
  final ({String path, int offset, bool truncated})? cursor;

  /// Bytes to read this cycle. Grows when one log line is longer than that.
  final int cap;
}

/// One script for every chat: `@@pr-log <i> <size> <from> <len> <S|D> <path>`,
/// a line, then exactly `len` raw bytes of the log from byte `from`, then a
/// newline. `D` continues from the saved cursor; `S` is a seed (the last
/// 1 MB, or the whole log if smaller) for a chat with no row, a different log,
/// or a log that got shorter. A log that isn't found prints nothing. All
/// chats together carry at most [_cycleBytes].
String syncScript(List<SyncTarget> targets) {
  final b = StringBuffer('left=$_cycleBytes; ');
  for (var i = 0; i < targets.length; i++) {
    final t = targets[i], c = t.cursor;
    final grown = t.cap > _deltaBytes;
    b.write('f=\$( ( ${locateLogScript(t.seat, exactOnly: true)} ) ); if [ -n "\$f" ]; then ');
    b.write('s=\$(wc -c < "\$f" | tr -d " "); ');
    b.write('from=${c?.offset ?? -1}; [ ${shQuote(c?.path ?? '')} = "\$f" ] || from=-1; ');
    b.write('[ "\$from" -gt "\$s" ] && from=-1; ');
    b.write('if [ "\$from" -lt 0 ]; then m=S; from=\$((s-${max(_seedBytes, t.cap)})); [ "\$from" -lt 0 ] && from=0; cap=${max(_seedBytes, t.cap)}; '
        'else m=D; cap=${t.cap}; fi; ');
    b.write('len=\$((s-from)); [ "\$len" -gt "\$cap" ] && len=\$cap; ');
    // A grown read is for one huge line: the shared budget doesn't apply.
    if (!grown) b.write('[ "\$len" -gt "\$left" ] && len=\$left; ');
    b.write('left=\$((left-len)); [ "\$left" -lt 0 ] && left=0; ');
    b.write('printf "@@pr-log $i %s %s %s %s %s\\n" "\$s" "\$from" "\$len" "\$m" "\$f"; ');
    b.write('[ "\$len" -gt 0 ] && tail -c +\$((from+1)) "\$f" | head -c "\$len"; printf "\\n$_endMark\\n"; fi; ');
  }
  b.write('true');
  return b.toString();
}

/// What the script found for one chat.
class SyncChunk {
  SyncChunk(this.index, this.size, this.from, this.seed, this.path, this.bytes);
  final int index;
  final int size;
  final int from;
  final bool seed;
  final String path;
  final Uint8List bytes;
}

/// Splits [syncScript]'s output by the lengths in its headers, so log bytes
/// are never mistaken for a header. Anything else (a login banner) is skipped.
List<SyncChunk> parseSyncOutput(Uint8List out) {
  final chunks = <SyncChunk>[];
  var pos = 0;
  while (pos < out.length) {
    var end = out.indexOf(10, pos);
    if (end < 0) break;
    final line = utf8.decode(out.sublist(pos, end), allowMalformed: true);
    pos = end + 1;
    if (!line.startsWith('@@pr-log ')) continue;
    final f = line.split(' ');
    if (f.length < 7) continue;
    final index = int.tryParse(f[1]), size = int.tryParse(f[2]), from = int.tryParse(f[3]), len = int.tryParse(f[4]);
    if (index == null || size == null || from == null || len == null || pos + len + _endMark.length + 2 > out.length) break;
    if (utf8.decode(out.sublist(pos + len, pos + len + _endMark.length + 2), allowMalformed: true) != '\n$_endMark\n') break;
    chunks.add(SyncChunk(index, size, from, f[5] == 'S', f.sublist(6).join(' '), out.sublist(pos, pos + len)));
    pos += len + _endMark.length + 2;
  }
  return chunks;
}

/// [script] in a shell on this machine.
Future<Uint8List> _runLocal(String script) async {
  final r = await Process.run('/bin/sh', ['-c', script], stdoutEncoding: null);
  return Uint8List.fromList(r.stdout as List<int>);
}

/// Keeps every live Claude chat on one host in [ChatCache] while the app is
/// open, so a chat opens from the cache. One batched command per cycle (every
/// [every], and soon after the host reports a change); a chat a screen has
/// open is left to that screen (see [openChatKeys]).
class ChatSync {
  ChatSync({
    required this.host,
    required this.seats,
    this.onLines,
    this.every = const Duration(seconds: 20), // 3 cycles a minute at rest, as the redesign's timer ran
    ChatCache? cache,
    Future<Uint8List> Function(String script)? exec,
  })  : _cache = cache,
        _exec = exec;

  final Host Function() host;

  /// The agents with a chat log.
  final List<Seat> Function() seats;

  /// Lines just saved for a chat, for its preview in the list.
  final void Function(String key, List<String> lines)? onLines;
  final Duration every;
  final ChatCache? _cache;
  final Future<Uint8List> Function(String script)? _exec;

  Timer? _timer, _soon;
  AppLifecycleListener? _lifecycle;
  bool _busy = false, _stopped = false, _background = false;
  int _fails = 0;
  DateTime _retryAt = DateTime(0);
  final _grow = <String, int>{};
  final _previewed = <String, int>{}; // chat key -> cursor offset its preview came from
  final _skipUntil = <String, DateTime>{}; // a line longer than _maxGrow: not read again for a while
  final _fresh = <String>{}; // chats saved to in the current cycle
  final _cameBack = <String>{}; // evicted chats seeded again because their agent asks: once per ask

  ChatCache? get _db => _cache ?? chatCache;

  void start() {
    _stopped = false;
    _timer ??= Timer.periodic(every, (_) => tick());
    try {
      _lifecycle ??= AppLifecycleListener(onStateChange: (s) {
        _background = s == AppLifecycleState.paused || s == AppLifecycleState.hidden;
        if (!_background) {
          _fails = 0;
          _retryAt = DateTime(0);
          unawaited(tick());
        }
      });
    } catch (_) {
      // No binding (a plain unit test): nothing to follow.
    }
    unawaited(tick());
  }

  void stop() {
    _stopped = true;
    _timer?.cancel();
    _soon?.cancel();
    _timer = _soon = null;
    _lifecycle?.dispose();
    _lifecycle = null;
  }

  /// The host reported a change: sync soon, once for a burst.
  void poke([Duration after = const Duration(seconds: 2)]) => _soon ??= Timer(after, () {
        _soon = null;
        unawaited(tick());
      });

  /// Backoff after a failure: 10, 20, 40 … up to 5 minutes. A success resets it.
  Duration get backoff => Duration(seconds: min(300, 10 * (1 << min(_fails - 1, 5))));

  Future<void> tick() async {
    if (_busy || _stopped || _background || DateTime.now().isBefore(_retryAt)) return;
    _busy = true;
    try {
      // A cycle that left a chat unread (the 1 MB budget ran out) goes on soon, not at the next timer tick.
      if (await cycle()) poke(const Duration(seconds: 1));
      _fails = 0;
    } on HostKeyChangedException {
      _stopped = true; // until the host is edited
    } catch (e) {
      _fails++;
      _retryAt = DateTime.now().add(backoff);
      logWarning('chat sync on ${host().name}: $e');
    } finally {
      _busy = false;
    }
  }

  /// One pull: read where each chat's saved lines end, ask the host for what
  /// is new, save it. True when a chat still has unread bytes (the cycle's budget ran out).
  Future<bool> cycle() async {
    final db = _db, h = host();
    if (db == null || (h.privateKeyPem == null && !h.isLocal)) return false;
    final targets = <SyncTarget>[];
    // The chat the person will open first gets the 1 MB budget: a seat asking for them, then the latest real reply or hook (not the pane's redraw time).
    final order = [...seats()]
      ..sort((a, b) {
        if (a.needsInput != b.needsInput) return a.needsInput ? -1 : 1;
        final x = a.lastActivityAt, y = b.lastActivityAt;
        if (x == null || y == null) return x == y ? 0 : (x == null ? 1 : -1);
        return y.compareTo(x);
      });
    db.syncPriority[h.id] = (
      rank: {for (final (i, s) in order.indexed) chatKey(s): i},
      asking: {for (final s in order) if (s.needsInput) chatKey(s)},
    );
    for (final s in order) {
      final key = chatKey(s);
      if (!s.isClaude || openChatKeys.contains(openKey(h.id, key))) continue;
      if (_skipUntil[key]?.isAfter(DateTime.now()) ?? false) continue;
      final cursor = await db.cursor(h.id, key);
      // Evicted (no log path): seeding it again would evict another, for ever. It comes back when the person opens it,
      // or once when its agent starts needing them (eviction then takes a lower chat).
      // shortcut: no preview or background updates for it until then; reseed on new work if that's missed.
      if (!s.needsInput) _cameBack.remove(key);
      if (cursor?.path == '' && !(s.needsInput && !_cameBack.contains(key))) continue;
      targets.add(SyncTarget(s, key, cursor, cap: _grow[key] ?? _deltaBytes));
    }
    // stop() may have run during the cursor reads: don't spawn a worker after it.
    if (targets.isEmpty || _stopped) return false;
    final script = syncScript(targets);
    // A grown read (one huge line, up to 16 MB) needs longer on a slow link: timing out would retry the same read for ever.
    final timeout = Duration(seconds: targets.any((t) => t.cap > _deltaBytes) ? 90 : 30);
    // A seed is up to 1 MB of JSON, so a cycle with one is compressed on the way.
    final seeding = targets.any((t) => t.cursor == null || t.cursor!.path == '');
    final exec = _exec;
    final out = exec != null ? await exec(script) : h.isLocal ? await _runLocal(script) : await HostWorker.of(h).run(script, timeout: timeout, zip: seeding);
    var behind = false;
    for (final c in parseSyncOutput(out)) {
      if (c.index < 0 || c.index >= targets.length) continue;
      final t = targets[c.index];
      if (c.bytes.length < c.size - c.from) behind = true;
      // A screen may have opened this chat while the command ran.
      if (openChatKeys.contains(openKey(h.id, t.key))) continue;
      await _apply(db, h.id, t, c);
    }
    // A preview also comes from lines saved earlier (an app restart, a chat the person just closed).
    for (final t in targets) {
      final cur = await db.cursor(h.id, t.key);
      if (cur == null || _previewed[t.key] == cur.offset) continue;
      _previewed[t.key] = cur.offset;
      if (_fresh.remove(t.key)) continue;
      final lines = await db.lastLines(h.id, t.key, 60);
      if (lines.isNotEmpty) onLines?.call(t.key, lines);
    }
    _fresh.clear();
    return behind;
  }

  Future<void> _apply(ChatCache db, String hostId, SyncTarget t, SyncChunk c) async {
    if (c.bytes.isEmpty) return;
    var bytes = c.bytes, from = c.from;
    final cap = c.seed ? max(_seedBytes, t.cap) : t.cap;
    // One log line longer than this read: read more of it next time.
    void grow() {
      if (c.bytes.length < cap) return;
      if (cap < _maxGrow) {
        _grow[t.key] = cap * 2;
      } else {
        _grow.remove(t.key);
        _skipUntil[t.key] = DateTime.now().add(const Duration(minutes: 10));
      }
    }

    if (c.seed && from > 0) {
      // The seed starts mid-line: begin at the next whole one.
      final nl = bytes.indexOf(10);
      if (nl < 0) return grow();
      bytes = bytes.sublist(nl + 1);
      from += nl + 1;
    }
    final last = bytes.lastIndexOf(10);
    if (last < 0) return grow();
    _grow.remove(t.key);
    final lines = const LineSplitter().convert(utf8.decode(bytes.sublist(0, last), allowMalformed: true));
    if (lines.isEmpty) return;
    final to = from + last + 1;
    final bool saved;
    if (c.seed) {
      // The ask's one comeback is spent only now that there is something to save: a full budget or a failed pull keeps it.
      if (t.cursor?.path == '') _cameBack.add(t.key);
      // Over an existing row: its media stays (a seat's new session keeps what the old one made).
      if (t.cursor != null) await db.restart(hostId, t.key, c.path, offset: from, truncated: from > 0, seeded: true);
      saved = await db.append(hostId, t.key, c.path, from, to, from > 0, lines, seed: t.cursor == null);
    } else {
      saved = await db.append(hostId, t.key, c.path, from, to, t.cursor!.truncated, lines);
    }
    if (saved) {
      _fresh.add(t.key);
      onLines?.call(t.key, lines);
    }
  }
}
