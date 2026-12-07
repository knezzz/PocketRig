import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/terminal/keys.dart';
import 'golden/fixtures.dart';

void main() {
  test('a node with attachmentType rex is a Rex seat; tmux and older daemons are not', () {
    Seat seat(Object? type) =>
        Seat.fromJson({'rigId': 'r', 'logicalId': 'dev.impl', 'canonicalSessionName': 'dev-impl@r', 'attachmentType': type});
    expect(seat('rex').inRex, isTrue);
    expect(seat('tmux').inRex, isFalse);
    expect(seat(null).inRex, isFalse);
  });

  test('terminal input becomes the daemon socket\'s key and text frames', () {
    expect(daemonTerminalFrames('hi\r'), [
      {'type': 'text', 'text': 'hi'},
      {'type': 'keys', 'keys': ['Enter']},
    ]);
    expect(daemonTerminalFrames('\x1b[A\x03\x7f'), [
      {'type': 'keys', 'keys': ['Up']},
      {'type': 'keys', 'keys': ['C-c']},
      {'type': 'keys', 'keys': ['BSpace']},
    ]);
    // A lone Escape is a key; an escape sequence it doesn't name goes as text, as OpenRig's web terminal sends it.
    expect(daemonTerminalFrames('\x1b'), [
      {'type': 'keys', 'keys': ['Escape']},
    ]);
    expect(daemonTerminalFrames('\x1b[1;2A'), [
      {'type': 'text', 'text': '\x1b[1;2A'},
    ]);
  });

  test('the multiplexer setting reads, writes, and is null on a daemon without it', () async {
    final posts = <Object?>[];
    var known = true;
    final client = OpenRigClient(homelab, httpClient: MockClient((req) async {
      expect(req.url.path, '/api/config/terminal.multiplexer');
      if (!known) return http.Response(jsonEncode({'error': "Unknown config key 'terminal.multiplexer'"}), 400);
      if (req.method == 'POST') {
        posts.add(jsonDecode(req.body));
        return http.Response(jsonEncode({'ok': true}), 200);
      }
      return http.Response(jsonEncode({'value': 'rex', 'source': 'file', 'defaultValue': 'tmux'}), 200);
    }));
    expect(await client.multiplexer(), 'rex');
    await client.setMultiplexer('tmux');
    expect(posts, [
      {'value': 'tmux'}
    ]);
    known = false;
    expect(await client.multiplexer(), isNull);
  });
}
