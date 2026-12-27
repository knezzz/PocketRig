import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:xterm/xterm.dart';

import '../api/openrig_client.dart' show OpenRigException;
import '../main.dart';
import '../ssh/host_keys.dart' show HostKeyChangedException;
import '../terminal/terminal_link.dart';
import '../terminal/transport.dart';

/// A live terminal's connection, for the terminal screen and a tile: it opens the target, and opens it again by itself when
/// the connection drops. tmux kept the session, so it comes back as it was. A session that ended stays ended
/// ('Session closed'), and a first connect that fails waits for the person.
mixin TerminalConnection<T extends StatefulWidget> on State<T> {
  Terminal get liveTerminal;
  TerminalTarget get liveTarget;
  void onTyped(String data);

  /// It is connected (again).
  void onConnected({required bool again}) {}

  TerminalTransport? transport;
  String? linkError;

  /// Lost, and being opened again.
  bool get reconnecting => _again;

  TerminalLink? _link;
  int _try = 0; // the newest connect; an older one still under way is dropped
  bool _again = false, _hidden = false;
  int _fails = 0;
  DateTime? _since;
  Timer? _retry;
  AppLifecycleListener? _life;

  @visibleForTesting
  static List<Duration> delays = const [
    Duration(milliseconds: 300),
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 10),
    Duration(seconds: 20),
    Duration(seconds: 30),
  ];

  /// Connects, or connects afresh. What was open is closed first, so a Reconnect never leaves the old one behind.
  Future<void> connect() {
    _again = false;
    _fails = 0;
    return _connect();
  }

  Future<void> _connect() async {
    final mine = ++_try;
    _retry?.cancel();
    _retry = null;
    _life ??= AppLifecycleListener(onHide: () => _hidden = true, onShow: _shown);
    final host = AppScope.read(context).active;
    if (host == null) return;
    final old = _link;
    _link = null;
    setState(() {
      transport = null;
      if (!_again) linkError = null;
    });
    bool alive() => mounted && mine == _try;
    try {
      await old?.close();
      if (!alive()) return;
      final link = await connectTerminal(host, liveTarget, liveTerminal, onInput: onTyped, alive: alive, onError: (m) {
        setState(() => linkError = m);
      }, onLost: _lost);
      if (link == null) return;
      final again = _again;
      _link = link;
      _again = false;
      _since = DateTime.now();
      setState(() {
        transport = link.transport;
        linkError = null;
      });
      onConnected(again: again);
    } catch (e) {
      if (!alive()) return;
      // Nothing to wait for: the key changed, or there is no key or session.
      final retry = _again && e is! HostKeyChangedException && !(e is OpenRigException && host.privateKeyPem == null);
      setState(() {
        if (!retry) _again = false;
        // One failed try is no news; from the second on the reason shows while it keeps trying.
        if (!retry || _fails > 1) linkError = e.toString();
      });
      if (retry) _schedule();
    }
  }

  void _lost() {
    // One that held is tried at once; one that drops as soon as it opens waits longer each time.
    if (_since case final s? when DateTime.now().difference(s) > const Duration(seconds: 10)) _fails = 0;
    final dead = _link;
    _link = null;
    unawaited(dead?.close());
    setState(() {
      transport = null;
      _again = true;
    });
    _schedule();
  }

  void _schedule() {
    final wait = delays[_fails.clamp(0, delays.length - 1)];
    _fails++;
    _retry?.cancel();
    _retry = null;
    if (!_hidden) _retry = Timer(wait, _connect); // hidden: when the app is back
  }

  void _shown() {
    _hidden = false;
    if (!_again || transport != null) return;
    _fails = 0;
    unawaited(_connect());
  }

  @override
  void dispose() {
    _try++;
    _retry?.cancel();
    _life?.dispose();
    _link?.close();
    super.dispose();
  }
}
