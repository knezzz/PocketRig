import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';

import 'golden/fixtures.dart' show homelab;

void main() {
  List<Map<String, Object?>> nodes(String rig) => [
        {'rigId': rig, 'logicalId': 'lead', 'canonicalSessionName': 'lead@$rig', 'runtime': 'claude-code'},
        {'rigId': rig, 'logicalId': 'impl', 'canonicalSessionName': 'impl@$rig', 'runtime': 'codex'},
      ];

  /// A daemon with three teams; [bulk] is the status of GET /api/rigs/nodes (200 serves it).
  (OpenRigClient, List<String>) daemon({int bulk = 200, String? omit, String? junk, int pad = 0, int rigs = 3}) {
    final paths = <String>[];
    final c = OpenRigClient(
        homelab,
        httpClient: MockClient((req) async {
          final p = req.url.path;
          paths.add(req.url.hasQuery ? '$p?${req.url.query}' : p);
          if (p == '/api/ps') return http.Response(jsonEncode([for (final id in [for (var i = 0; i < rigs; i++) String.fromCharCode(97 + i % 26) + (i < 26 ? '' : '$i')]) {'rigId': id, 'name': id, 'nodeCount': 2}]), 200);
          if (p == '/api/rigs/nodes') {
            if (bulk != 200) return http.Response(jsonEncode({'error': 'Rig "nodes" not found'}), bulk);
            final ids = req.url.queryParameters['ids']!.split(',');
            return http.Response(
                jsonEncode({
                  'rigs': {
                    for (final id in ids)
                      if (id != omit) id: id == junk ? {'error': 'x'} : [...nodes(id), if (pad > 0) {'logicalId': 'pad', 'canonicalSessionName': 'p' * pad, 'runtime': 'codex'}]
                  }
                }),
                200);
          }
          final m = RegExp(r'^/api/rigs/(\w+)/nodes$').firstMatch(p);
          if (m != null) return http.Response(jsonEncode(nodes(m.group(1)!)), 200);
          if (RegExp(r'^/api/rigs/\w+$').hasMatch(p)) return http.Response(jsonEncode({'representative': null}), 200);
          return http.Response('no', 404);
        }));
    return (c, paths);
  }

  int reads(List<String> paths, RegExp re) => paths.where(re.hasMatch).length;
  final perTeam = RegExp(r'^/api/rigs/\w+/nodes$');

  test('the teams\' seats come in one read, not one per team, and are the same seats', () async {
    final (c, paths) = daemon();
    final got = await c.rigsWithSeats();
    expect(reads(paths, RegExp(r'^/api/rigs/nodes\?ids=a%2Cb%2Cc$')), 1);
    expect(reads(paths, perTeam), 0);
    expect([for (final r in got) r.seats.map((s) => s.sessionName).toList()], [
      ['lead@a', 'impl@a'],
      ['lead@b', 'impl@b'],
      ['lead@c', 'impl@c'],
    ]);
  });

  test('only the teams whose seats are stale are asked for, and one team is read on its own', () async {
    final (c, paths) = daemon();
    final first = await c.rigsWithSeats();
    paths.clear();
    final known = {for (final r in first) r.rig.id: r.seats};
    await c.rigsWithSeats(known: known, reuse: (r) => r.id == 'a');
    expect(reads(paths, RegExp(r'^/api/rigs/nodes\?ids=b%2Cc$')), 1);
    paths.clear();
    await c.rigsWithSeats(known: known, reuse: (r) => r.id != 'c');
    expect(reads(paths, RegExp(r'^/api/rigs/nodes')), 0, reason: 'one team: its own read, as before');
    expect(reads(paths, RegExp(r'^/api/rigs/c/nodes$')), 1);
  });

  test('a daemon without the bulk read (404) is read team by team, and not asked for it again', () async {
    final (c, paths) = daemon(bulk: 404);
    final got = await c.rigsWithSeats();
    expect(got.map((r) => r.seats.length), [2, 2, 2]);
    expect(reads(paths, perTeam), 3);
    paths.clear();
    await c.rigsWithSeats();
    expect(reads(paths, RegExp(r'^/api/rigs/nodes')), 0, reason: 'known to be missing');
  });

  test('a failed bulk read (500) falls back to team reads for that round and the next few', () async {
    final (c, paths) = daemon(bulk: 500);
    final got = await c.rigsWithSeats();
    expect(got.map((r) => r.seats.length), [2, 2, 2]);
    expect(reads(paths, perTeam), 3);
    paths.clear();
    await c.rigsWithSeats();
    expect(reads(paths, RegExp(r'^/api/rigs/nodes')), 0, reason: 'a slow round is not a missing route: skipped for a few rounds, not for good');
  });

  test('a team missing from the answer, or whose value is not a list, is read on its own', () async {
    final (c, paths) = daemon(omit: 'b', junk: 'c');
    final got = await c.rigsWithSeats();
    expect(got.map((r) => r.seats.length), [2, 2, 2], reason: 'no team comes back empty');
    expect(reads(paths, perTeam), 2);
    expect(reads(paths, RegExp(r'^/api/rigs/(b|c)/nodes$')), 2);
  });

  test('an answer over 200 KB is decoded the same', () async {
    final (c, _) = daemon(pad: 300000);
    final got = await c.rigsWithSeats();
    expect(got.map((r) => r.seats.length), [3, 3, 3]);
    expect(got.first.seats.last.sessionName!.length, 300000);
  });

  test('more than 100 teams are asked for in reads of 100', () async {
    final (c, paths) = daemon(rigs: 230);
    final got = await c.rigsWithSeats();
    expect(got, hasLength(230));
    expect(reads(paths, RegExp(r'^/api/rigs/nodes')), 3);
    expect(reads(paths, perTeam), 0);
  });

  test('after a failed bulk read the next 3 rounds read the teams, then bulk is tried again', () async {
    final (c, paths) = daemon(bulk: 500);
    await c.rigsWithSeats();
    for (var i = 0; i < 3; i++) {
      paths.clear();
      await c.rigsWithSeats();
      expect(reads(paths, RegExp(r'^/api/rigs/nodes')), 0, reason: 'round ${i + 1} after the failure');
      expect(reads(paths, perTeam), 3);
    }
    paths.clear();
    await c.rigsWithSeats();
    expect(reads(paths, RegExp(r'^/api/rigs/nodes')), 1, reason: 'the fourth round asks again');
  });
}
