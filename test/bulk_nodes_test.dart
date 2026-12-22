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
  (OpenRigClient, List<String>) daemon({int bulk = 200}) {
    final paths = <String>[];
    final c = OpenRigClient(
        homelab,
        httpClient: MockClient((req) async {
          final p = req.url.path;
          paths.add(req.url.hasQuery ? '$p?${req.url.query}' : p);
          if (p == '/api/ps') return http.Response(jsonEncode([for (final id in ['a', 'b', 'c']) {'rigId': id, 'name': id, 'nodeCount': 2}]), 200);
          if (p == '/api/rigs/nodes') {
            if (bulk != 200) return http.Response(jsonEncode({'error': 'Rig "nodes" not found'}), bulk);
            final ids = req.url.queryParameters['ids']!.split(',');
            return http.Response(jsonEncode({'rigs': {for (final id in ids) id: nodes(id)}}), 200);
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

  test('a failed bulk read (500) falls back to team reads for that round and is tried again the next', () async {
    final (c, paths) = daemon(bulk: 500);
    final got = await c.rigsWithSeats();
    expect(got.map((r) => r.seats.length), [2, 2, 2]);
    expect(reads(paths, perTeam), 3);
    paths.clear();
    await c.rigsWithSeats();
    expect(reads(paths, RegExp(r'^/api/rigs/nodes')), 1, reason: 'a slow round is not a missing route');
  });
}
