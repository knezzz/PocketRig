import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../api/openrig_client.dart';
import '../data/agent_jobs.dart';
import '../data/git_status.dart';
import '../data/projects.dart';
import '../data/rig_spec.dart';
import '../data/subagents.dart';
import '../models.dart';
import 'host_keys.dart';
import 'ssh_link.dart';
import 'ssh_log.dart';

/// Opens an authenticated SSH connection to [host] over Tailscale.
///
/// The host key is pinned on first use and checked on every connect after
/// that ([HostKeyChangedException] when it differs). [onHostKey] sees the
/// key either way, so the host editor can show it. With [pin] off nothing
/// is saved (the editor's connection test).
Future<SSHClient> sshConnect(Host host, {bool pin = true, void Function(String type, String fingerprint)? onHostKey}) =>
    SshLog.instance.track(host, 'connect ${host.sshUser}@${host.address}:${host.sshPort}',
        () => sshGated(host, () => _sshConnect(host, pin: pin, onHostKey: onHostKey)));

/// sshd drops a burst of new connections (MaxStartups) and then penalises the source address, which refuses more: so many
/// handshakes at once feed their own refusal. [sshGated] runs [connect] with at most [maxHandshakes] of them in flight per
/// computer, started [handshakeGap] apart, and after a refusal ('Connection closed before authentication') fails fast for a
/// cool-down (30 s, doubling to 2 min) instead of retrying into the penalty. One success clears it. Per isolate: a worker
/// isolate has its own gate.
const maxHandshakes = 3;
const handshakeGap = Duration(milliseconds: 150);
const authTimeout = Duration(seconds: 10);
DateTime Function() sshClock = DateTime.now;

class _Gate {
  int running = 0;
  final waiting = <Completer<void>>[];
  DateTime? coolUntil;
  Duration cool = Duration.zero;
  DateTime lastStart = DateTime.fromMillisecondsSinceEpoch(0);
}

final _gates = <String, _Gate>{};
int _leaseCount = 0;
bool _exitHeard = false;

/// How long a caller waits for a handshake slot, and how long a worker may hold one (connect 8 s + authentication 10 s + room):
/// a worker killed mid-connect never reports, so its slot comes back by itself.
const maxQueueWait = Duration(seconds: 30);
const maxLease = Duration(seconds: 25);

/// A slot granted to a worker isolate.
class _Lease {
  _Lease(this.hostId);
  final String hostId;
  bool granted = false;
  bool done = false;
  Timer? limit;
}

final _leases = <String, _Lease>{};

void _endLease(String id, {required bool refused, required bool ok}) {
  final l = _leases[id];
  if (l == null || l.done) return;
  l.done = true;
  l.limit?.cancel();
  if (l.granted) _release(l.hostId, refused: refused, ok: ok, counted: refused || ok);
  _leases.remove(id);
}

/// True for the error sshd's refusal shows as.
bool sshRefused(Object e) => e is SSHAuthAbortError || e.toString().contains('closed before authentication');

Future<T> sshGated<T>(Host host, Future<T> Function() connect) async {
  final remote = _remoteGate;
  if (remote != null) {
    // A worker isolate: the one gate lives in the main isolate; ask it for a slot, and tell it how the connect went.
    final isolate = '${Isolate.current.hashCode}-', lease = '$isolate${_leaseCount++}';
    // If this isolate dies mid-connect the gate hears it and takes all its slots back. Once per isolate: a port gets one exit
    // message however often it is added, with the last response.
    if (!_exitHeard) {
      _exitHeard = true;
      Isolate.current.addOnExitListener(remote, response: ['exited', isolate]);
    }
    final reply = ReceivePort();
    remote.send(['acquire', reply.sendPort, host.id, host.name, lease]);
    final denied = await reply.first;
    reply.close();
    if (denied is String) throw OpenRigException(denied);
    try {
      final r = await connect();
      remote.send(['release', lease, false, true]);
      return r;
    } catch (e) {
      remote.send(['release', lease, sshRefused(e), false]);
      rethrow;
    }
  }
  await _acquire(host.id, host.name);
  try {
    final r = await connect();
    _release(host.id, refused: false, ok: true);
    return r;
  } catch (e) {
    _release(host.id, refused: sshRefused(e), ok: false);
    rethrow;
  }
}

Future<void> _acquire(String id, String name) async {
  final g = _gates.putIfAbsent(id, _Gate.new);
  _failFastIfCooling(name, g);
  if (g.running >= maxHandshakes) {
    final w = Completer<void>();
    g.waiting.add(w);
    // The slot is handed over, still counted in running. Nobody waits for ever: a queue stuck behind slow handshakes says so.
    await w.future.timeout(maxQueueWait, onTimeout: () {
      g.waiting.remove(w);
      throw OpenRigException('Too many connections to $name are waiting. Try again in a moment.');
    });
  } else {
    g.running++;
  }
  try {
    _failFastIfCooling(name, g); // it may have started cooling while this waited for a slot
    final wait = handshakeGap - sshClock().difference(g.lastStart);
    g.lastStart = sshClock().add(wait.isNegative ? Duration.zero : wait);
    if (!wait.isNegative && wait > Duration.zero) await Future<void>.delayed(wait);
  } catch (_) {
    _release(id, refused: false, ok: false, counted: false);
    rethrow;
  }
}

void _release(String id, {required bool refused, required bool ok, bool counted = true}) {
  final g = _gates[id];
  if (g == null) return;
  if (counted) {
    if (ok) {
      g.coolUntil = null;
      g.cool = Duration.zero;
    } else if (refused) {
      g.cool = g.cool == Duration.zero ? const Duration(seconds: 30) : Duration(seconds: (g.cool.inSeconds * 2).clamp(30, 120));
      g.coolUntil = sshClock().add(g.cool);
    }
  }
  if (g.waiting.isNotEmpty) {
    g.waiting.removeAt(0).complete(); // hands its slot on
  } else {
    g.running--;
  }
}

/// The gate's door for worker isolates (the chat tails, ChatSync): a port in the main isolate that grants slots; a worker calls
/// [useSshGate] with it first, and its [sshConnect]s then ask it. Lazy; one per app.
SendPort get sshGatePort => _server ??= _startServer();
SendPort? _server;
SendPort? _remoteGate;

SendPort _startServer() {
  final port = ReceivePort();
  port.listen((m) {
    final msg = m as List;
    switch (msg[0]) {
      case 'acquire':
        final reply = msg[1] as SendPort, hostId = msg[2] as String;
        final lease = _leases[msg[4] as String] = _Lease(hostId);
        _acquire(hostId, msg[3] as String).then((_) {
          if (lease.done) {
            _leases.remove(msg[4] as String);
            return _release(hostId, refused: false, ok: false, counted: false); // its worker died in the queue
          }
          lease.granted = true;
          lease.limit = Timer(maxLease, () => _endLease(msg[4] as String, refused: false, ok: false));
          reply.send(null);
        }, onError: (Object e) {
          _leases.remove(msg[4] as String);
          reply.send(e is OpenRigException ? e.message : '$e');
        });
      case 'release':
        _endLease(msg[1] as String, refused: msg[2] as bool, ok: msg[3] as bool);
      case 'exited':
        for (final MapEntry(key: id, value: l) in _leases.entries.toList()) {
          if (!id.startsWith(msg[1] as String)) continue;
          if (!l.granted) l.done = true; // still queued: the grant gives its slot straight back
          _endLease(id, refused: false, ok: false);
        }
    }
  });
  return port.sendPort;
}

/// In a worker isolate: gate its SSH connects through the main isolate's gate.
void useSshGate(SendPort? gate) => _remoteGate = gate;

void _failFastIfCooling(String name, _Gate g) {
  final until = g.coolUntil;
  if (until == null || !sshClock().isBefore(until)) return;
  final t = until.toLocal();
  throw OpenRigException('sshd on $name is refusing new connections (too many at once). Trying again at '
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}.');
}

@visibleForTesting
void resetSshGates() => _gates.clear();

Future<SSHClient> _sshConnect(Host host,
    {bool pin = true, void Function(String type, String fingerprint)? onHostKey}) async {
  final pem = host.privateKeyPem;
  if (pem == null) {
    throw OpenRigException('No SSH key saved for ${host.name}. Add one in Computers.');
  }
  final keys = await sshIdentities(pem, host.keyPassphrase);
  final socket = await sshSocket(host);
  String? seenType, seen;
  final client = SSHClient(
    socket,
    username: host.sshUser,
    identities: keys,
    algorithms: sshAlgorithms,
    // A terminal's pty and shell requests go out together: one round trip less.
    pipelineChannelRequests: true,
    onVerifyHostKey: (type, fingerprint) {
      seenType = type;
      seen = utf8.decode(fingerprint, allowMalformed: true);
      onHostKey?.call(type, seen!);
      return checkHostKey(host.hostKeyFingerprint, seen!) != HostKeyCheck.changed;
    },
  );
  try {
    await client.authenticated.timeout(authTimeout); // a half-open connection would sit until the server drops it
  } catch (e) {
    client.close();
    if (seen != null && checkHostKey(host.hostKeyFingerprint, seen!) == HostKeyCheck.changed) {
      throw HostKeyChangedException(host, seenType ?? '?', seen!);
    }
    rethrow;
  }
  if (pin && host.hostKeyFingerprint == null && seen != null) {
    host
      ..hostKeyFingerprint = seen
      ..hostKeyType = seenType;
    await persistHostKeys?.call();
  }
  if (socket is LiveSocket) watchLink(client, socket);
  return client;
}

/// How a socket to an address is opened. Tests replace it.
@visibleForTesting
Future<SSHSocket> Function(String address, int port, Duration timeout) socketConnect = LiveSocket.connect;

final _lanSince = <String, DateTime>{};

/// True while [host]'s SSH goes over its local network address.
bool sshOverLan(Host host) => _lanSince.containsKey(host.id);

/// How long the preferred address has the field to itself before the other one is tried beside it.
@visibleForTesting
Duration raceAfter = const Duration(milliseconds: 400);

/// Connects to the host's SSH port: [Host.address] (Tailscale) first, and [Host.lanAddress] too when that fails or hasn't
/// answered within [raceAfter]; the first to answer is used. So a stalled tailnet costs [raceAfter], not a whole timeout. The
/// LAN, once it won, goes first for a minute.
Future<SSHSocket> sshSocket(Host host) async {
  final lan = host.lanAddress?.trim();
  if (lan == null || lan.isEmpty || lan == host.address) {
    _lanSince.remove(host.id);
    return socketConnect(host.address, host.sshPort, const Duration(seconds: 8));
  }
  final since = _lanSince[host.id];
  final lanFirst = since != null && DateTime.now().difference(since) < const Duration(minutes: 1);
  final (first, second) = lanFirst ? (lan, host.address) : (host.address, lan);
  final won = Completer<(SSHSocket, String)>();
  Object? firstError;
  var failed = 0, secondTried = false;
  void Function()? trySecond;
  void dial(String address) => socketConnect(address, host.sshPort, const Duration(seconds: 5)).then((s) {
        won.isCompleted ? s.destroy() : won.complete((s, address));
      }, onError: (Object e) {
        if (address == first) firstError = e;
        if (++failed == 2 && !won.isCompleted) won.completeError(firstError ?? e);
        trySecond?.call();
      });
  trySecond = () {
    if (secondTried || won.isCompleted) return;
    secondTried = true;
    dial(second);
  };
  final race = Timer(raceAfter, trySecond);
  dial(first);
  try {
    final (socket, address) = await won.future;
    if (address == lan) {
      // Keep the original time while it's still LAN, so the tailnet is retried each minute.
      _lanSince[host.id] = (lanFirst ? since : null) ?? DateTime.now();
    } else {
      _lanSince.remove(host.id);
    }
    return socket;
  } finally {
    race.cancel();
  }
}

class _Pooled {
  _Pooled(this.key, this.connecting);
  final String key;
  final Future<SSHClient> connecting;
  SSHClient? client;
  int leases = 0;
  bool dead = false;

  /// Channels its sshd allows, once it refused one more (a low MaxSessions). See [SshPool.failed].
  int? room;
  Timer? idle;
  DateTime lastUsed = DateTime.now();
  Future<bool>? check;
}

/// One shared [SSHClient] per host for the main isolate, so opening a chat, a
/// file or a git status doesn't pay a TCP, key-exchange and auth handshake each
/// time. [lease] hands out the connection, [release] returns it; it closes
/// [idleAfter] after the last lease. A closed or failed connection is dropped,
/// so the next lease connects again.
///
/// shortcut: past [maxLeases] at once on a connection (sshd's MaxSessions is 10
/// by default) it opens another connection instead of making callers wait.
/// Upgrade to a waiting queue if hosts see too many parallel connections.
class SshPool {
  SshPool(this._connect,
      {this.idleAfter = const Duration(minutes: 2), this.maxLeases = 8, this.staleAfter = const Duration(seconds: 15), this.busyPing = const Duration(seconds: 15)});

  final Future<SSHClient> Function(Host host) _connect;
  final Duration staleAfter;

  /// How long [failed] waits for a ping: a transfer past the watchdog queues the ping behind its own data.
  final Duration busyPing;
  final Duration idleAfter;
  final int maxLeases;
  final _all = <_Pooled>[];

  /// A key that changes when the host's address, user or key does.
  static String keyOf(Host h) => '${h.id}|${h.address}|${h.sshPort}|${h.sshUser}|${h.privateKeyPem.hashCode}';

  Future<SSHClient> lease(Host host, {int retries = 1}) async {
    final key = keyOf(host);
    var e = _all.where((p) => p.key == key && !p.dead && p.leases < (p.room ?? maxLeases)).firstOrNull;
    if (e == null) {
      final p = e = _Pooled(key, _connect(host));
      _all.add(p);
      p.connecting.then((c) {
        p.client = c;
      }, onError: (Object _) {
        p.dead = true;
        _all.remove(p);
      });
    }
    // Time since anyone last leased or released it, even if a lease is still held (the daemon tunnel holds one).
    final stale = DateTime.now().difference(e.lastUsed) > staleAfter;
    e.lastUsed = DateTime.now();
    e.leases++;
    e.idle?.cancel();
    e.idle = null;
    try {
      final c = await e.connecting;
      // A dead TCP link (network change, NAT timeout) isn't `isClosed` and
      // keepalives never time out, so an idle client is pinged before reuse.
      if (!c.isClosed) {
        // Concurrent leases wait for the one check instead of skipping it.
        if (stale) {
          final p = e;
          p.check ??= _alive(c).whenComplete(() => p.check = null);
        }
        final check = e.check;
        if (check == null || await check) return c;
      }
    } catch (_) {
      e.leases--;
      rethrow;
    }
    // The server dropped it while idle: forget it and connect again.
    e.leases--;
    _drop(e);
    if (retries == 0) throw StateError('SSH connection closed while connecting');
    return lease(host, retries: retries - 1);
  }

  /// Leases a connection and opens a long-lived channel on it with [body] (a terminal). When the server refuses the channel,
  /// [body] runs on another connection (see [failed]). The caller releases the client; a failed [body] releases it here.
  Future<(SSHClient, T)> openChannel<T>(Host host, Future<T> Function(SSHClient client) body) async {
    for (var tries = 0;; tries++) {
      final c = await lease(host);
      try {
        return (c, await body(c));
      } catch (e) {
        final refused = e is SSHChannelOpenError;
        if (refused) await failed(c, error: e);
        release(c);
        if (!refused || tries == 3) rethrow;
      }
    }
  }

  void release(SSHClient client) {
    final e = _all.where((p) => p.client == client).firstOrNull;
    if (e == null) {
      client.close();
      return;
    }
    if (e.leases > 0) e.leases--;
    e.lastUsed = DateTime.now();
    if (client.isClosed) {
      _drop(e);
    } else if (e.leases == 0) {
      e.idle = Timer(idleAfter, () => _drop(e));
    }
  }

  /// Whether [c] answers a ping within [wait]. A link that delivers nothing at all for [silence] is dead sooner: during a
  /// transfer the ping's answer queues behind the data, but then the data itself keeps arriving.
  static Future<bool> _alive(SSHClient c, [Duration wait = const Duration(seconds: 3)]) async {
    final socket = LiveSocket.of(c);
    final answered = c.ping().then((_) => true, onError: (Object _) => false);
    var left = wait;
    while (left > Duration.zero) {
      final slice = socket != null && silence < left ? silence : left;
      final before = socket?.bytesIn;
      final r = await answered.then<bool?>((v) => v).timeout(slice, onTimeout: () => null);
      if (r != null) return r;
      if (socket != null && socket.bytesIn == before) return false;
      left -= slice;
    }
    return false;
  }

  /// See [_alive].
  static const silence = Duration(seconds: 5);

  Timer? _closing;

  /// [closeIdle] after [grace]: a glance at another app shouldn't cost a handshake on the way back. [checkAll] calls it off.
  void closeIdleSoon([Duration grace = const Duration(seconds: 30)]) {
    _closing?.cancel();
    _closing = Timer(grace, closeIdle);
  }

  /// Checks every pooled client (the app came back to the foreground).
  void checkAll() {
    _closing?.cancel();
    _closing = null;
    for (final e in _all.toList()) {
      if (e.client case final c?) unawaited(failed(c));
    }
  }

  /// Closes connections nobody is using (the app went to the background).
  void closeIdle() {
    _closing?.cancel();
    _closing = null;
    for (final e in _all.where((p) => p.leases == 0).toList()) {
      _drop(e);
    }
  }

  /// A call on [client] threw: if it no longer answers, drop it so the next lease reconnects.
  /// True when it was dropped.
  /// A refused channel open ([error] is an SSHChannelOpenError) drops it without asking: a ping needs no channel, so a connection
  /// whose slots all leaked still answers it and would be kept for good. Its slots go with it (they are keyed by the client).
  /// Unless others are on it (an open terminal): then it is only full, a server with a low MaxSessions, and takes no more leases
  /// than it has now, so the caller gets another connection and theirs lives on.
  Future<bool> failed(SSHClient client, {Object? error}) async {
    final e = _all.where((p) => p.client == client).firstOrNull;
    if (e == null) return false;
    if (error is SSHChannelOpenError) {
      if (e.leases > 1) {
        e.room = e.leases - 1;
        return false;
      }
    } else if (await _alive(client, busyPing)) {
      return false;
    }
    _drop(e);
    return true;
  }

  void _drop(_Pooled e) {
    e.dead = true;
    e.idle?.cancel();
    _all.remove(e);
    e.client?.close();
  }

  /// Connections open now (tests).
  @visibleForTesting
  int get open => _all.length;
}

/// The app's pool: everything on the main isolate shares it.
final sshPool = SshPool(sshConnect);

/// Runs [command] the way sshd would: `$SHELL -c`, stderr dropped.
Future<String> runLocal(String command, {void Function(String soFar)? onOutput}) async {
  final p = await Process.start(Platform.environment['SHELL'] ?? '/bin/zsh', ['-c', command]);
  unawaited(p.stderr.drain<void>());
  final all = StringBuffer();
  await for (final chunk in p.stdout.transform(const Utf8Decoder(allowMalformed: true))) {
    all.write(chunk);
    onOutput?.call(all.toString());
  }
  await p.exitCode;
  return all.toString();
}

/// One SSH connection for a batch of short, non-interactive commands.
/// What a path is on a host, see [SshExec.folderCheck].
enum FolderState { folder, file, missing }

/// sshd allows 10 channels (MaxSessions) on one connection, and a lease is not a channel: two calls on one lease, or a call whose
/// caller stopped waiting, each still hold one. So a call waits here for one of [channelsPerConnection] slots, and the slot comes
/// back only when its channel has ended or been closed, never when the caller gave up. Past the cap sshd refuses
/// (SSHChannelOpenError), which is what scrolling a long list over one slow connection did.
const channelsPerConnection = 8;

class _Slots {
  int used = 0;
  final waiting = <Completer<void>>[];
}

final _slots = Expando<_Slots>('ssh channel slots');

/// Ends [s] and what it runs in its pty. dartssh2's `close` only says no more input is coming and waits for the program to end,
/// which an attached tmux never does: on a shared connection that would leave it attached. (An exec needs no more than `close`:
/// see [diesWithChannel].)
void endSession(SSHSession s) => s.channel.destroy();

/// An exec channel and the slot it holds.
class SshChannel {
  SshChannel._(this.session, this._release);
  final SSHSession session;
  final void Function() _release;

  /// Closes the channel on sshd and gives its slot back (once).
  void close() {
    session.close();
    _release();
  }
}

/// [command] wrapped so that it dies with its channel. sshd keeps a session counted (MaxSessions 10) until the remote process
/// EXITS, and closing a non-pty exec channel does not kill it: so a call the app gave up on kept its slot on sshd for as long as
/// the command ran. sshd closes the command's stdin when the channel goes (as the tail relies on); a watcher reading it then
/// stops the command and its children, if it is still running (one that already ended normally leaves what it started alone).
/// Runs in /bin/sh whatever the login shell is. Not for a command that is fed stdin ([SshExec.runWithInput]).
String diesWithChannel(String command, {@visibleForTesting String shell = '/bin/sh'}) {
  final inner = 'exec 3<&0; set -m 2>/dev/null; $shell -c ${shQuote(command)} <&3 & t=\$!; '
      '{ cat <&3 >/dev/null; kill -0 \$t 2>/dev/null && { kill -s TERM -- -\$t || kill -s TERM \$t; pkill -TERM -P \$t; }; } >/dev/null 2>&1 & wait \$t';
  return '/bin/sh -c ${shQuote(inner)}';
}

/// The caller gave up (its timeout, the watchdog) before its channel opened: nothing is opened for it.
class _Abandoned implements Exception {
  const _Abandoned();
  @override
  String toString() => 'The call was abandoned before its channel opened.';
}

/// Waits for one of [c]'s [channelsPerConnection] slots and returns what gives it back (once). Whatever holds a channel on the
/// connection takes one first: an exec, and a terminal's shell too, since sshd counts both. [abandoned] true once the slot is
/// ours: the caller has already given up, so it passes straight on and this throws.
Future<void Function()> takeSlot(SSHClient c, {bool Function()? abandoned}) async {
  final s = _slots[c] ??= _Slots();
  if (s.used >= channelsPerConnection) {
    final w = Completer<void>();
    s.waiting.add(w);
    await w.future; // the slot passes to this waiter as it is given back
  } else {
    s.used++;
  }
  var released = false;
  void release() {
    if (released) return;
    released = true;
    if (s.waiting.isNotEmpty) {
      s.waiting.removeAt(0).complete();
    } else {
      s.used--;
    }
  }

  if (abandoned?.call() ?? false) {
    release();
    throw const _Abandoned();
  }
  return release;
}

/// Runs [command] on a new channel of [c], after a free slot. With [held], the channel is recorded there at once, and a caller that
/// gave up ([ChannelHold.close]) before it opened gets none: the slot goes on and the channel, if it opened meanwhile, is closed.
Future<SshChannel> openChannel(SSHClient c, String command, {ChannelHold? held}) async {
  final release = await takeSlot(c, abandoned: () => held?.abandoned ?? false);
  try {
    final session = await c.execute(command);
    session.done.then((_) => release(), onError: (_) => release()); // the command ended on its own
    final channel = SshChannel._(session, release);
    held?.channel = channel;
    if (held?.abandoned ?? false) {
      channel.close();
      throw const _Abandoned();
    }
    return channel;
  } catch (_) {
    release();
    rethrow;
  }
}

/// The channel a call is using, so a call that is abandoned (its timeout, the watchdog) can close it, or stop it opening one.
class ChannelHold {
  SshChannel? channel;
  bool abandoned = false;
  void close() {
    abandoned = true;
    channel?.close();
  }
}

class SshExec {
  SshExec._(this._client, this._host) : _fake = null;

  /// Runs over [client] (tests).
  @visibleForTesting
  SshExec.over(SSHClient client, Host host)
      : _client = client,
        _host = host,
        _fake = null;

  /// The pool this connection came from, and how long a call may run before the link is checked.
  @visibleForTesting
  static SshPool pool = sshPool;
  @visibleForTesting
  static Duration watchdog = const Duration(seconds: 20);

  /// This machine: commands run in a local shell, files are read directly.
  SshExec._local(Host host)
      : _client = null,
        _host = host,
        _fake = null;

  bool get _local => _client == null && _fake == null;

  /// A host that answers commands with [run] (tests and goldens).
  @visibleForTesting
  SshExec.fake(Future<String> Function(String command) run, {bool neverOpens = false})
      : _client = null,
        _host = null,
        _fake = run,
        _fakeNeverOpens = neverOpens;

  SSHClient? _client;
  final Host? _host;
  final Future<String> Function(String command)? _fake;

  /// A fake whose command fails before its channel opens: [run]'s error is then not reported through `onStarted`.
  bool _fakeNeverOpens = false;

  /// Tests replace this to talk to a fake host instead of opening SSH.
  @visibleForTesting
  static Future<SshExec> Function(Host host)? debugConnect;

  static Future<SshExec> connect(Host host) async => debugConnect != null
      ? debugConnect!(host)
      : host.isLocal
          ? SshExec._local(host)
          : SshExec._(await pool.lease(host), host);

  /// Connects, runs [body], and closes the connection however it ends; a failed connect throws from here too.
  static Future<T> use<T>(Host host, Future<T> Function(SshExec ssh) body) async {
    final ssh = await connect(host);
    try {
      return await body(ssh);
    } finally {
      ssh.close();
    }
  }

  /// [onOutput] gets all of stdout so far, each time more arrives.
  ///
  /// [logOutput] false keeps the output out of the SSH log (a big binary result).
  /// [onStarted] is called once the command has been handed to the host (the exec channel is open): an error after that may
  /// have happened with the command already running, one before it certainly did not.
  Future<String> run(String command,
      {void Function(String soFar)? onOutput, void Function()? onStarted, bool logOutput = true, Duration? timeout}) async {
    if (_fake != null) {
      if (!_fakeNeverOpens) onStarted?.call();
      final out = await _fake(command);
      onOutput?.call(out);
      return out;
    }
    // A call that ends any way but its own (the timeout, the watchdog, an error) closes its channel, so its slot comes back.
    var reopened = false;
    while (true) {
      final held = ChannelHold();
      final used = _client;
      try {
        final call = SshLog.instance.track(_host!, command, () async {
          return _watched(() => _run(command, onOutput, onStarted, held));
        }, show: (s) => logOutput ? s : '(${s.length} characters, not logged)');
        return await (timeout == null ? call : call.timeout(timeout));
      } catch (e) {
        held.close();
        // The channel never opened (the command did not run): the pool gives this connection to nobody more, so take another, once.
        if (e is SSHChannelOpenError && !reopened) {
          reopened = true;
          await _reopen(used);
          continue;
        }
        rethrow;
      }
    }
  }

  Future<void>? _reopening;

  /// Takes a fresh connection in place of [failed]: calls that fail together share one lease, and one that finds it already
  /// replaced takes none (a second lease written over the first would never be released).
  Future<void> _reopen(SSHClient? failed) {
    if (_client != failed) return Future.value();
    return _reopening ??= pool.lease(_host!).then((c) {
      _client = c;
      if (failed != null) pool.release(failed); // still open when others use it
    }).whenComplete(() => _reopening = null);
  }

  /// Runs [f] on this connection. A silently dead link makes a call hang rather
  /// than throw: still running after [watchdog], the link is checked, and a dead
  /// one is dropped and the call fails. Holds for exec and SFTP alike, leased or not.
  Future<T> _watched<T>(Future<T> Function() f) async {
    final c = _client;
    if (c == null) return f();
    final dead = Completer<T>();
    final watch = Timer(watchdog, () async {
      if (await pool.failed(c) && !dead.isCompleted) dead.completeError(_lost());
    });
    try {
      final r = await Future.any([f(), dead.future]);
      // dartssh2 ends a call on a closed client with its partial output, not an error.
      if (c.isClosed) throw _lost();
      return r;
    } catch (err) {
      unawaited(pool.failed(c, error: err));
      rethrow;
    } finally {
      watch.cancel();
    }
  }

  OpenRigException _lost() => OpenRigException('Lost the SSH connection to ${_host?.name ?? 'the computer'}.');

  Future<String> _run(String command, void Function(String soFar)? onOutput, void Function()? onStarted, ChannelHold held) async {
    if (_local) {
      onStarted?.call();
      return runLocal(command, onOutput: onOutput);
    }
    final channel = await openChannel(_client!, diesWithChannel(command), held: held);
    try {
      onStarted?.call();
      unawaited(channel.session.stderr.drain<void>());
      final all = StringBuffer();
      await for (final chunk in channel.session.stdout.cast<List<int>>().transform(const Utf8Decoder(allowMalformed: true))) {
        all.write(chunk);
        onOutput?.call(all.toString());
      }
      return all.toString();
    } finally {
      channel.close();
    }
  }

  /// Runs [command] with [input] on its stdin, so a secret is never in the command line. It has no timeout: its caller waits for the
  /// command (the watchdog still ends a dead link). Not logged: the log shows only [command].
  /// Tests read what a fake was given from [fakeInput].
  Future<String> runWithInput(String command, String input) async {
    if (_fake != null) {
      fakeInput = input;
      return _fake(command);
    }
    return SshLog.instance.track(_host!, command, () => _watched(() async {
          if (_local) {
            final p = await Process.start(Platform.environment['SHELL'] ?? '/bin/zsh', ['-c', command]);
            unawaited(p.stderr.drain<void>());
            p.stdin.write(input);
            await p.stdin.close();
            final out = await p.stdout.transform(const Utf8Decoder(allowMalformed: true)).join();
            await p.exitCode;
            return out;
          }
          final channel = await openChannel(_client!, command);
          try {
            final session = channel.session;
            unawaited(session.stderr.drain<void>());
            session.stdin.add(utf8.encode(input));
            await session.stdin.close();
            return await session.stdout.cast<List<int>>().transform(const Utf8Decoder(allowMalformed: true)).join();
          } finally {
            channel.close();
          }
        }), show: (s) => s);
  }

  @visibleForTesting
  String? fakeInput;

  /// Runs [command] in the user's login shell, for PATH from the login files
  /// (Homebrew's git, gh and tmux on macOS). It isn't interactive, so anything
  /// added to PATH only in .zshrc is missing, so Homebrew's folders are
  /// appended as a fallback: path_helper keeps inherited entries, and Apple
  /// Silicon Homebrew often sets PATH only in .zshrc.
  Future<String> runLogin(String command, {void Function(String soFar)? onOutput, void Function()? onStarted, Duration? timeout}) => run(
      'PATH="\$PATH:/opt/homebrew/bin:/usr/local/bin" exec "\${SHELL:-/bin/sh}" -lc ${shQuote(command)}',
      onOutput: onOutput,
      onStarted: onStarted,
      timeout: timeout);

  /// Copies [bytes] into the host's upload folder as [name] over SFTP and
  /// returns its full path there, for the agent to read.
  Future<String> upload(String name, Uint8List bytes) async {
    const dir = r'"$HOME"/.cache/pocketrig/uploads';
    final abs = (await run('mkdir -p $dir && cd $dir && pwd')).trim();
    if (!abs.startsWith('/')) throw OpenRigException('Couldn\'t make the upload folder on ${_host?.name ?? 'the computer'}.');
    final path = '$abs/$name';
    if (_fake != null) {
      await _fake('upload $path ${bytes.length}');
      return path;
    }
    if (_local) {
      await File(path).writeAsBytes(bytes);
      return path;
    }
    await _watched(() async {
    final sftp = await _client!.sftp();
    try {
      final f = await sftp.open(path,
          mode: SftpFileOpenMode.create | SftpFileOpenMode.write | SftpFileOpenMode.truncate);
      try {
        await f.writeBytes(bytes);
      } finally {
        await f.close();
      }
    } finally {
      sftp.close();
    }
    });
    return path;
  }

  /// Branch, changes and PR for [folder] in one round trip.
  Future<GitStatus> gitStatus(String folder) async => GitStatus.parse(await runLogin(GitStatus.script(shellDir(folder))));

  /// Processes the agents in tmux [session] started: shells, servers, MCP.
  Future<List<AgentJob>> agentJobs(String session, {int lines = 1}) async =>
      AgentJob.parse(await runLogin(AgentJob.script(session, lines: lines)));

  /// Ends tmux session [name] and everything in it. True when it's gone.
  Future<bool> killTmuxSession(String name) async {
    // `=` asks tmux for this exact name; quoted with it, since zsh expands a bare `=word`.
    final q = shQuote('=$name');
    final out = await runLogin('tmux kill-session -t $q 2>/dev/null; tmux has-session -t $q 2>/dev/null && echo alive || echo gone');
    return out.contains('gone');
  }

  /// Stops an agent's job and everything it started; how many processes are
  /// still running 5 s later, or -1 when the job was no longer in [session] and nothing was signalled. Through the login shell
  /// (Homebrew's tmux is on its PATH), and then under `sh`: the login shell may be zsh, which doesn't split `$all` into pids.
  Future<int> stopJob(int pid, {String? session}) async =>
      AgentJob.stillRunning(await runLogin('sh -c ${shQuote(AgentJob.stopScript(pid, session: session))}'));

  /// Every running Claude Code subagent on the host.
  Future<List<Subagent>> subagents() async => Subagent.parse(await run('sh -c ${shQuote(Subagent.script())}'));

  /// RigSpec files under [projectPath]: YAML files with top-level `name:` and
  /// `pods:`. Skips dependency and build folders; capped so a huge tree
  /// can't hang the screen.
  ///
  /// Throws when it couldn't look: the folder can't be opened, or macOS kept
  /// SSH out of it (Documents, Desktop and Downloads need Full Disk Access
  /// for remote users) and nothing was found.
  Future<List<RigSpecFile>> findRigSpecs(String projectPath) async {
    final dir = shellDir(projectPath);
    final out = await run(findSpecsCommand(dir));
    final root = (await run('cd $dir 2>/dev/null && pwd')).trim();
    final lines = const LineSplitter().convert(out).map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    final specs = [
      for (final line in lines)
        if (!line.startsWith('pocketrig-')) RigSpecFile(path: line, projectPath: root.isEmpty ? projectPath : root),
    ]..sort((a, b) => a.relativePath.compareTo(b.relativePath));
    final shown = displayPath(projectPath);
    if (lines.contains('pocketrig-no-folder')) {
      throw OpenRigException('Couldn\'t open $shown on ${_host?.name ?? 'the computer'}. It doesn\'t exist there, '
          'or macOS keeps SSH out of it. On the computer: $_fullDiskAccess');
    }
    final denied =
        int.tryParse(lines.firstWhere((l) => l.startsWith('pocketrig-denied '), orElse: () => '').split(' ').last) ?? 0;
    if (specs.isEmpty && denied > 0) {
      throw OpenRigException(
          'macOS didn\'t let SSH read $denied folder${denied == 1 ? '' : 's'} in $shown, so team files '
          'there can\'t be found. On the computer: $_fullDiskAccess');
    }
    return specs;
  }

  static const _fullDiskAccess =
      'System Settings → General → Sharing → Remote Login (i) → turn on "Allow full disk access for remote users".';

  /// The search, run from [dir]: specs, then `pocketrig-denied <n>` for the
  /// folders find wasn't allowed into, or `pocketrig-no-folder`.
  @visibleForTesting
  static String findSpecsCommand(String dir) => 'cd $dir 2>/dev/null || { echo pocketrig-no-folder; exit 0; }; '
      'PR_ERR="\${TMPDIR:-/tmp}/pocketrig-find-\$\$"; export PR_ERR; : > "\$PR_ERR"; $findSpecsScript; '
      'echo "pocketrig-denied \$(grep -c -E \'not permitted|Permission denied\' "\$PR_ERR")"; rm -f "\$PR_ERR"';

  /// Every YAML up to 5 folders deep that has top-level `name:` and `pods:`.
  /// Contents are checked before the cap: a project with hundreds of other
  /// YAML files (Maestro flows, CI, i18n) must not crowd out its rig specs.
  /// `grep -l` over batches keeps it to a few processes, not two per file.
  /// find's errors go to `$PR_ERR` when set, so blocked folders can be told
  /// apart from folders without specs.
  @visibleForTesting
  static const findSpecsScript =
      r'''find "$PWD" -maxdepth 5 \( -name node_modules -o -name .git -o -name build -o -name dist -o -name .dart_tool -o -name Pods -o -name .gradle -o -name .symlinks \) -prune -o -type f \( -name '*.yaml' -o -name '*.yml' \) -size -256k -exec grep -lE '^pods:' {} + 2>>"${PR_ERR:-/dev/null}" | while IFS= read -r f; do grep -qE '^name:' "$f" && printf '%s\n' "$f"; done | head -n 200''';

  /// The checked-out branch of [folder], or null outside a git checkout.
  Future<String?> branch(String folder) async {
    final b = (await run('cd ${shellDir(folder)} 2>/dev/null && git rev-parse --abbrev-ref HEAD 2>/dev/null')).trim();
    return b.isEmpty ? null : b;
  }

  /// [folder]'s git worktrees with what's not pushed, main checkout first;
  /// empty outside a git checkout. One git lists but whose folder is gone is left out (nothing is pruned in the repo).
  Future<List<Worktree>> worktrees(String folder) async {
    final all = Worktree.parse(await run(Worktree.script(shellDir(folder))));
    return [for (final (i, w) in all.indexed) if (i == 0 || !w.missing) w];
  }

  /// The repo's local branch names (what `git worktree add -b` would collide with).
  Future<Set<String>> localBranches(String repo) async => {
        for (final l in (await run('cd ${shellDir(repo)} 2>/dev/null && git for-each-ref --format="%(refname:short)" refs/heads 2>/dev/null')).split('\n'))
          if (l.trim().isNotEmpty) l.trim()
      };

  /// The names already under `<repo>/.claude/worktrees` (git worktrees or stray folders): a new one may not reuse them.
  Future<Set<String>> worktreeFolders(String repo) async => {
        for (final l in (await run('cd ${shellDir(repo)} 2>/dev/null && ls -1 .claude/worktrees 2>/dev/null')).split('\n'))
          if (l.trim().isNotEmpty) l.trim()
      };

  /// A new worktree at `<repo>/.claude/worktrees/<name>` on a new branch [name]
  /// from the main checkout's HEAD. Returns its path; throws with git's message.
  Future<String> addWorktree(String repo, String name) async {
    final path = '$repo/.claude/worktrees/${name.replaceAll('/', '-')}';
    await _git(repo, 'worktree add -b ${shQuote(name)} ${shQuote(path)}');
    // Locally ignored (never committed), or the main checkout shows the folder as a change.
    await run('cd ${shellDir(repo)} && x="\$(git rev-parse --git-common-dir)/info/exclude" && mkdir -p "\${x%/*}" && '
        '{ grep -qxF /.claude/worktrees/ "\$x" 2>/dev/null || echo /.claude/worktrees/ >> "\$x"; }');
    return path;
  }

  /// Removes a worktree; git refuses when it has uncommitted changes unless [force]. The branch stays. [path] is quoted for
  /// the shell, and `--` ends git's options, so a name with spaces, quotes or a leading dash is one argument.
  Future<void> removeWorktree(String repo, String path, {bool force = false}) async {
    try {
      await _git(repo, 'worktree remove ${force ? '--force ' : ''}-- ${shQuote(path)}');
    } on OpenRigException catch (e) {
      // git passed its own checks and then couldn't empty the folder (something still writing there): it has already
      // forgotten the worktree, so a second remove would say "not a working tree". Delete what it left.
      if (!e.message.contains('failed to delete')) rethrow;
      await _deleteForgotten(repo, path);
    }
  }

  /// The rest of a folder git was deleting. `rm -rf`, so the host checks first: git no longer lists it, it is not a
  /// repository of its own, and it is not the project or above it.
  Future<void> _deleteForgotten(String repo, String path) async {
    const ok = '@@pocketrig-git-ok';
    final p = shQuote(path);
    // The list first, on its own: piped straight into `!`, a git that failed would read as "not listed".
    final out = await run('cd ${shellDir(repo)} && l=\$(git worktree list --porcelain) && '
        '! printf \'%s\\n\' "\$l" | grep -qxF ${shQuote('worktree $path')} && '
        '[ ! -d $p/.git ] && case "\$(pwd -P)/" in $p/*) false ;; esac && rm -rf -- $p 2>&1 && echo $ok');
    if (out.contains(ok)) return;
    // rm's first line names the file that stopped it; the later ones only say its folders aren't empty.
    final why = out.trim().split('\n').first;
    // git has dropped it by now, so the app can't offer it again: say what is left and why.
    throw OpenRigException(why.startsWith('rm:')
        ? 'Couldn\'t empty $path: something there is still open or being written, or it is not yours to delete ($why). '
            'Git no longer lists it, so stop that and remove the folder yourself.'
        : 'Couldn\'t finish deleting $path. $why'.trim());
  }

  /// Relinks a worktree whose repository was moved, or that lost its `.git`, so git can list its changes and remove it.
  /// A folder it can't relink (or git before 2.30) is left for `git worktree remove` to refuse.
  Future<void> repairWorktree(String repo, String path) =>
      run('cd ${shellDir(repo)} 2>/dev/null && git worktree repair -- ${shQuote(path)} 2>/dev/null');

  /// The uncommitted and untracked files of the worktree at [path] (`git status --porcelain`, minus the status codes). A
  /// folder with only untracked files shows as the folder.
  Future<List<String>> worktreeChanges(String path) async {
    // Without a .git here, status would answer for the main checkout around it.
    final out = await run('cd ${shellDir(path)} 2>/dev/null && [ -e .git ] && git status --porcelain 2>/dev/null');
    return [for (final l in out.split('\n')) if (l.length > 3) l.substring(3)];
  }

  /// run() doesn't check exit codes, so a marker tells success from git's error text.
  Future<void> _git(String repo, String args) async {
    const ok = '@@pocketrig-git-ok';
    // LC_ALL=C: removeWorktree reads git's message.
    final out = await run('cd ${shellDir(repo)} && LC_ALL=C git $args 2>&1 && echo $ok');
    if (!out.contains(ok)) throw OpenRigException(out.trim().split('\n').last);
  }

  /// [folder]'s GitHub repo URL and its latest pull requests, from `gh`
  /// (login shell, for Homebrew's PATH). Null when gh can't tell.
  Future<(String, List<PullRequest>)?> github(String folder) async {
    const mark = '@@pocketrig-prs';
    final out = await runLogin('cd ${shellDir(folder)} 2>/dev/null && command -v gh >/dev/null && '
        'gh repo view --json url -q .url 2>/dev/null && echo $mark && '
        'gh pr list --state all --limit 5 --json ${PullRequest.fields} 2>/dev/null; true');
    final at = out.indexOf(mark);
    if (at < 0) return null;
    return (out.substring(0, at).trim(), PullRequest.parseList(out.substring(at + mark.length)));
  }

  /// One pull request by its URL, from `gh` (login shell, for Homebrew's PATH). Null when gh can't tell.
  Future<PullRequest?> pullRequest(Uri url) async =>
      PullRequest.parse(await runLogin('command -v gh >/dev/null && '
          'gh pr view ${shQuote(url.toString())} --json ${PullRequest.fields} 2>/dev/null; true'));

  /// A text file, at most 256 KB.
  Future<String> readFile(String path) async {
    // stderr is dropped, so a failed read would look like an empty file. On
    // failure, read again for head's own reason ("No such file or directory",
    // "Operation not permitted").
    final out = await run('head -c 262144 -- QQ || { printf pocketrig-unreadable:; head -c 1 -- QQ 2>&1 >/dev/null; }'
        .replaceAll('QQ', shQuote(path)));
    if (out.startsWith('pocketrig-unreadable:')) {
      final why = out.substring('pocketrig-unreadable:'.length).split(':').last.trim();
      throw OpenRigException('Couldn\'t read $path on ${_host?.name ?? 'the computer'}: '
          '${why.isEmpty ? 'unknown error' : why}.'
          '${why.contains('not permitted') ? ' macOS keeps SSH out of its folder. On the computer: $_fullDiskAccess, '
              'then turn Remote Login off and on.' : ''}');
    }
    return out;
  }

  /// Which of [paths] (absolute or `~/`) this login can read as files:
  /// reading a byte also catches folders and macOS keeping SSH out.
  Future<Set<String>> readable(List<String> paths) async {
    if (paths.isEmpty) return {};
    final out = _fake != null
        ? await _fake('readable ${paths.join('\n')}')
        : await run([
            for (final (i, p) in paths.indexed) 'head -c 1 -- ${shellDir(p)} >/dev/null 2>&1 && echo $i;',
            'true',
          ].join(' '));
    return {
      for (final l in const LineSplitter().convert(out))
        if (int.tryParse(l.trim()) case final i? when i >= 0 && i < paths.length) paths[i],
    };
  }

  /// A file's bytes over SFTP (images and videos the agent made), at most
  /// [maxBytes].
  Future<Uint8List> download(String path, {int maxBytes = 100 << 20}) async {
    if (_fake != null) return base64Decode((await _fake('download $path')).trim());
    final shown = _host?.name ?? 'the computer';
    if (_local) {
      final f = File(path);
      final size = await f.length();
      if (size > maxBytes) throw OpenRigException('$path is ${size >> 20} MB, too big to open.');
      return f.readAsBytes();
    }
    return _watched(() async {
    final sftp = await _client!.sftp();
    try {
      final f = await sftp.open(path);
      try {
        final size = (await f.stat()).size ?? 0;
        if (size > maxBytes) {
          throw OpenRigException('$path is ${size >> 20} MB, too big to open on the phone.');
        }
        return await f.readBytes();
      } finally {
        await f.close();
      }
    } on SftpStatusError catch (e) {
      final denied = e.code == SftpStatusCode.permissionDenied;
      throw OpenRigException('Couldn\'t read $path on $shown: ${e.message}.'
          '${denied ? ' macOS may keep SSH out of its folder. On the computer: $_fullDiskAccess' : ''}');
    } finally {
      sftp.close();
    }
    });
  }

  /// Replaces [path] with [text] (a saved rig spec).
  Future<void> writeFile(String path, String text) => run('printf \'%s\' ${shQuote(text)} > ${shQuote(path)}');

  /// The absolute form of a folder path (expands `~/`).
  /// What [path] is on the host (`~` allowed): a folder (with its absolute path), a file, or nothing: one shell check.
  Future<(FolderState, String?)> folderCheck(String path) async {
    final d = shellDir(path);
    final out = (await run('if [ -d $d ]; then cd $d && pwd; elif [ -e $d ]; then echo @@pocketrig-file; '
            'else echo @@pocketrig-nodir; fi'))
        .trim();
    if (out.contains('@@pocketrig-file')) return (FolderState.file, null);
    if (out.isEmpty || out.contains('@@pocketrig-nodir')) return (FolderState.missing, null);
    return (FolderState.folder, out.split('\n').last.trim());
  }

  /// The folders inside [path] (`~` allowed), one call: its absolute path, then each folder with whether it is a git
  /// checkout. Hidden folders are left out. [FolderListing.state] says when [path] is missing, a file or unreadable.
  Future<FolderListing> listFolders(String path) async {
    final d = shellDir(path);
    final out = await run('d=$d; if [ -d "\$d" ]; then if cd "\$d" 2>/dev/null; then echo @@pocketrig-folders; pwd; '
        'for f in */; do [ -d "\$f" ] || continue; n=\${f%/}; if [ -e "\$f.git" ]; then echo "g \$n"; else echo "- \$n"; fi; done | head -n 500; '
        'else echo @@pocketrig-unreadable; fi; elif [ -e "\$d" ]; then echo @@pocketrig-file; else echo @@pocketrig-nodir; fi');
    return parseFolderListing(out);
  }

  Future<String> resolve(String path) async => (await run('cd ${shellDir(path)} && pwd')).trim();

  bool _released = false;

  /// Hands the connection back to the pool; it closes after it has been idle a while.
  void close() {
    if (_released) return;
    _released = true;
    if (_client case final c?) pool.release(c);
  }
}

/// How a folder listing ended: its folders, or why not.
enum ListingState { ok, missing, file, unreadable }

/// What [SshExec.listFolders] read: [path] (absolute) and its [folders] (name, is a git checkout).
class FolderListing {
  const FolderListing(this.state, {this.path, this.folders = const []});
  final ListingState state;
  final String? path;
  final List<(String, bool)> folders;
}

FolderListing parseFolderListing(String out) {
  if (out.contains('@@pocketrig-file')) return const FolderListing(ListingState.file);
  if (out.contains('@@pocketrig-nodir')) return const FolderListing(ListingState.missing);
  if (out.contains('@@pocketrig-unreadable')) return const FolderListing(ListingState.unreadable);
  final lines = out.split('\n').map((l) => l.trimRight()).where((l) => l.isNotEmpty).toList();
  final at = lines.indexOf('@@pocketrig-folders');
  if (at < 0 || at + 1 >= lines.length) return const FolderListing(ListingState.missing);
  return FolderListing(ListingState.ok, path: lines[at + 1], folders: [
    for (final l in lines.skip(at + 2))
      if (l.length > 2) (l.substring(2), l.startsWith('g ')),
  ]);
}
