import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/ui/main_agent.dart';

import 'golden/fixtures.dart' show homelab;

var rigReads = 0;

OpenRigClient client({Object? rig, bool rigFails = false, bool Function()? failNow}) => OpenRigClient(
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
      if (p == '/api/rigs/r1') rigReads++;
      if (p == '/api/rigs/r1') return rigFails || (failNow?.call() ?? false) ? http.Response('boom', 500) : http.Response(jsonEncode({'rig': {}, 'nodes': [], 'edges': [], 'representative': rig}), 200);
      return http.Response('no', 404);
    }));

void main() {
  test('the team\'s main agent is the daemon\'s representative: one seat, matched by its session name', () async {
    final seats = await client(rig: 'lead@team').seats('r1');
    expect(seats.map((s) => s.isMain), [true, false]);
  });

  test('the representative is read once per rig while its seats stay as they are, and a failed read keeps the last known one', () async {
    rigReads = 0;
    var fail = false;
    final c = client(rig: 'lead@team', failNow: () => fail);
    expect((await c.seats('r1')).first.isMain, isTrue);
    expect((await c.seats('r1')).first.isMain, isTrue);
    expect(rigReads, 1, reason: 'the second poll reuses it');
    fail = true;
    expect((await c.seats('r1')).first.isMain, isTrue, reason: 'no flicker when a read would fail');
  });

  test('a daemon that fails the first representative read is not asked again on every poll', () async {
    rigReads = 0;
    final c = client(rigFails: true);
    for (var i = 0; i < 6; i++) {
      await c.seats('r1');
    }
    expect(rigReads, 1, reason: 'six polls, one failed read: it is asked again only after the cache ages out (5 min)');
  });

  test('a pull to refresh asks again for a main that failed to read, and keeps one that was read', () async {
    rigReads = 0;
    final failed = client(rigFails: true);
    await failed.seats('r1');
    failed.retryFailedReads();
    await failed.seats('r1');
    expect(rigReads, 2, reason: 'the failed first read is asked again at once');
    rigReads = 0;
    final ok = client(rig: 'lead@team');
    await ok.seats('r1');
    ok.retryFailedReads();
    await ok.seats('r1');
    expect(rigReads, 1, reason: 'a main that was read stays cached');
  });

  test('a cached representative is read again after 5 minutes, so a changed lead shows with the same seat count', () async {
    rigReads = 0;
    var now = DateTime(2026, 12, 19, 12);
    final c = client(rig: 'lead@team')..mainClock = () => now;
    await c.seats('r1');
    now = now.add(const Duration(minutes: 4));
    await c.seats('r1');
    expect(rigReads, 1, reason: 'still fresh at 4 minutes');
    now = now.add(const Duration(minutes: 2));
    await c.seats('r1');
    expect(rigReads, 2, reason: 'read again at 6 minutes');
  });

  test('a failed re-read after 5 minutes keeps the last main and waits again, not on every poll', () async {
    rigReads = 0;
    var now = DateTime(2026, 12, 19, 12);
    final c = client(rig: 'lead@team', failNow: () => rigReads >= 2)..mainClock = () => now;
    await c.seats('r1');
    now = now.add(const Duration(minutes: 6));
    final seats = await c.seats('r1');
    expect(rigReads, 2, reason: 'asked at 6 minutes, and failed');
    expect(seats.where((s) => s.isMain).map((s) => s.logicalId), ['lead'], reason: 'the last main stays');
    now = now.add(const Duration(minutes: 1));
    await c.seats('r1');
    expect(rigReads, 2, reason: 'not asked again a minute later');
  });

  test('no representative (none or several roots), or a failed read: no main agent, and the seats still list', () async {
    expect((await client(rig: null).seats('r1')).any((s) => s.isMain), isFalse);
    expect((await client(rigFails: true).seats('r1')).map((s) => s.logicalId), ['lead', 'impl']);
    expect((await client(rigFails: true).seats('r1')).any((s) => s.isMain), isFalse);
  });

  testWidgets('the star follows the seat, and only the main one has it', (tester) async {
    final seats = await client(rig: 'impl@team').seats('r1');
    await tester.pumpWidget(MaterialApp(home: Column(children: [for (final s in seats) MainMarkOfSeat(s)])));
    expect(find.byIcon(Icons.star_rounded), findsOneWidget);
  });
}
