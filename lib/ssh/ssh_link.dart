import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

/// The ciphers in order of what they cost here, not in dartssh2's order. All of dartssh2's crypto is plain Dart: its AES-GCM
/// moves about 0.8 MB/s where ChaCha20-Poly1305 moves 18 MB/s (tool/ssh_bench), and GCM came first, so every byte of
/// a terminal, a chat log and a download paid for it. OpenSSH's own first choice is ChaCha20-Poly1305 too. The same five
/// ciphers are offered, so any server that connected before still does.
const sshAlgorithms = SSHAlgorithms(cipher: [
  SSHCipherType.chacha20poly1305,
  SSHCipherType.aes256ctr,
  SSHCipherType.aes128ctr,
  SSHCipherType.aes256gcm,
  SSHCipherType.aes128gcm,
]);

final _identities = <(String, String?), Future<List<SSHKeyPair>>>{};

/// The key pairs in [pem], decoded once per app run: a passphrase goes through bcrypt, about half a second of
/// Dart, which every connection used to pay on the UI isolate. That one decode runs on an isolate of its own. In memory only,
/// where the key and its passphrase already are.
Future<List<SSHKeyPair>> sshIdentities(String pem, String? passphrase) {
  final key = (pem, passphrase);
  final cached = _identities[key];
  if (cached != null) return cached;
  if (_identities.length >= 32) _identities.clear(); // edited keys: never more than a few are live
  final locked = passphrase != null && passphrase.isNotEmpty;
  final decoded = _identities[key] = locked ? _decodeAway(pem, passphrase) : Future.sync(() => SSHKeyPair.fromPem(pem, passphrase));
  decoded.then((_) {}, onError: (Object _) {
    _identities.remove(key); // a wrong passphrase isn't kept
  });
  return decoded;
}

/// On its own so the closure sent to the isolate captures only the two strings.
Future<List<SSHKeyPair>> _decodeAway(String pem, String passphrase) => Isolate.run(() => SSHKeyPair.fromPem(pem, passphrase));

/// A TCP socket for SSH that counts what arrives, so a link that went silent can be told from a busy one, and that sends
/// each keystroke at once (TCP_NODELAY, as ssh does) instead of holding it for the last one's ACK.
class LiveSocket implements SSHSocket {
  LiveSocket(this._socket) {
    try {
      _socket.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {
      // Already closed: the handshake says so.
    }
  }

  static Future<SSHSocket> connect(String address, int port, Duration timeout) async =>
      LiveSocket(await Socket.connect(address, port, timeout: timeout));

  static final _of = Expando<LiveSocket>();

  /// The socket under [client], when [watchLink] watches it.
  static LiveSocket? of(SSHClient client) => _of[client];

  final Socket _socket;

  /// Bytes received so far.
  int bytesIn = 0;

  @override
  late final Stream<Uint8List> stream = _socket.map((b) {
    bytesIn += b.length;
    return b;
  });

  @override
  StreamSink<List<int>> get sink => _socket;
  @override
  Future<void> get done => _socket.done;
  @override
  Future<void> close() async => _socket.close();
  @override
  void destroy() => _socket.destroy();
  @override
  Future<void> flush() => _socket.flush();
}

/// How often a link is looked at, and after how many silent looks it is dead. dartssh2 sends a keepalive every 10 s, which a
/// live server answers, so a live link is never silent this long.
@visibleForTesting
Duration linkTick = const Duration(seconds: 5);
const linkSilentTicks = 4;

/// Closes [client] once its link has been silent for [linkSilentTicks] looks. dartssh2's keepalive never gives up: with the
/// network gone (no FIN, no RST: a sleeping laptop, a changed Wi-Fi, a NAT that forgot) a terminal or a followed log sat
/// frozen, looking live, until TCP itself gave up many minutes later. Closed, they reconnect.
///
/// Counts looks rather than time: after the phone slept, one late look isn't a silent half minute.
void watchLink(SSHClient client, LiveSocket socket) {
  LiveSocket._of[client] = socket;
  var seen = socket.bytesIn, silent = 0;
  final timer = Timer.periodic(linkTick, (t) {
    if (client.isClosed) return t.cancel();
    if (socket.bytesIn != seen) {
      seen = socket.bytesIn;
      silent = 0;
    } else if (++silent >= linkSilentTicks) {
      t.cancel();
      unawaited(client.close());
      socket.destroy(); // close() would wait to flush into the void
    }
  });
  client.done.then((_) => timer.cancel(), onError: (Object _) => timer.cancel());
}
