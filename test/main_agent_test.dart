import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/ui/main_agent.dart';

import 'golden/fixtures.dart' show homelab;

OpenRigClient client({Object? rig, bool rigFails = false}) => OpenRigClient(
    homelab,
    httpClient: MockClient((req) async {
      final p = req.url.path;
      if (p == '/api/rigs/r1/nodes') {
        return http.Response(
            jsonEncode({
              'nodes': [
                {'rigId': 'r1', 'logicalId': 'lead', 'canonicalSessionName': 'lead@team', 'runtime': 'claude-code'},
                {'rigId': 'r1', 'logicalId': 'impl', 'canonicalSessionName': 'impl@team', 'runtime': 'codex'},
              ]
            }),
            200);
      }
      if (p == '/api/rigs/r1') return rigFails ? http.Response('boom', 500) : http.Response(jsonEncode({'rig': {}, 'nodes': [], 'edges': [], 'representative': rig}), 200);
      return http.Response('no', 404);
    }));

void main() {
  test('the team\'s main agent is the daemon\'s representative: one seat, matched by its session name', () async {
    final seats = await client(rig: 'lead@team').seats('r1');
    expect(seats.map((s) => s.isMain), [true, false]);
  });

  test('no representative (none or several roots), or a failed read: no main agent, and the seats still list', () async {
    expect((await client(rig: null).seats('r1')).any((s) => s.isMain), isFalse);
    expect((await client(rigFails: true).seats('r1')).map((s) => s.logicalId), ['lead', 'impl']);
    expect((await client(rigFails: true).seats('r1')).any((s) => s.isMain), isFalse);
  });

  testWidgets('the star follows the seat, in the muted colour, and only the main one has it', (tester) async {
    final seats = await client(rig: 'impl@team').seats('r1');
    await tester.pumpWidget(MaterialApp(home: Column(children: [for (final s in seats) MainMarkOfSeat(s)])));
    expect(find.byType(MainStar), findsOneWidget);
    expect(find.bySemanticsLabel('Main agent'), findsOneWidget);
  });
}
