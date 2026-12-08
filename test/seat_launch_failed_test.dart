import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/project_tally.dart';
import 'package:pocket_rig/ui/rigs_home.dart' show rigTier, seatVisible;
import 'package:pocket_rig/ui/rig/seats_tab.dart' show SeatRow, seatTask;
import 'package:pocket_rig/ui/progress_bar.dart' show ContextBar;
import 'package:pocket_rig/ui/status_shape.dart';
import 'package:pocket_rig/ui/theme.dart';

import 'golden/fixtures.dart';

void main() {
  test('a seat that did not launch is Failed wherever its state is read, and its team is never all idle', () {
    // As the daemon reports it: a session, nothing running in it, the launch failed.
    final failed = Seat.fromJson({'rigId': 'r1', 'logicalId': 'qa', 'runtime': 'codex', 'startupStatus': 'failed', 'latestError': 'codex: command not found'});
    final idle = Seat.fromJson({'rigId': 'r1', 'logicalId': 'lead', 'runtime': 'claude-code', 'startupStatus': 'ready'});
    final team = RigWithSeats(Rig(id: 'r1', name: 'crew', nodeCount: 2, runningCount: 2, attentionCount: 0, status: 'running'), [idle, failed]);
    expect(failed.state, SeatState.failed);
    expect(Status.of(failed.state), Status.failed);
    expect(seatTask(failed), 'Didn\'t start: codex: command not found');
    expect(rigStatus(team, null), Status.failed);
    expect(rigTier(team), lessThan(3), reason: 'not all idle');
    expect(SeatTally(null, [team], const []).counts[Status.failed], 1);
    expect(seatVisible(failed, DateTime.now()), isTrue, reason: 'its row is on the team card');
    expect(Fleet.seatActive(failed), isTrue, reason: 'the sidebar lists it');
  });

  testWidgets('the rig page: a seat that did not launch is red with the daemon\'s reason and a Retry; a healthy one has neither',
      (tester) async {
    final store = await installFakes();
    final posts = <(String, Map)>[];
    OpenRigClient.factory = (h) => OpenRigClient(h,
        eventSource: ({rigId, replay, lastEventId}) => const Stream.empty(),
        httpClient: MockClient((req) async {
          if (req.url.path.startsWith('/api/seat/launch/')) posts.add((req.url.path, jsonDecode(req.body) as Map));
          return http.Response(jsonEncode({'ok': true}), 200);
        }));
    final failed = Seat.fromJson({
      'rigId': 'r1',
      'logicalId': 'core.qa',
      'runtime': 'codex',
      'canonicalSessionName': 'core-qa@crew',
      'startupStatus': 'failed',
      'latestError': 'codex: command not found',
      'contextUsage': {'usedPercentage': 42, 'availability': 'known'},
    });
    final fine = Seat.fromJson({'rigId': 'r1', 'logicalId': 'core.lead', 'runtime': 'claude-code', 'startupStatus': 'ready'});
    expect(failed.launchFailed, isTrue);
    expect(fine.launchFailed, isFalse);
    await tester.pumpWidget(AppScope(
      store: store,
      child: MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        home: Scaffold(
          body: Column(children: [
            SeatRow(seat: failed, onTap: () {}, onMore: () {}),
            SeatRow(seat: fine, onTap: () {}, onMore: () {}),
          ]),
        ),
      ),
    ));
    expect(find.text('Didn\'t start: codex: command not found'), findsOneWidget);
    expect(tester.widget<Text>(find.text('Didn\'t start: codex: command not found')).style!.color, Tokens.light.removed);
    final marks = tester.widgetList<StatusShape>(find.byType(StatusShape)).toList();
    expect([for (final m in marks) m.status], [Status.failed, Status.idle], reason: 'the failed seat\'s mark is the red one');
    expect(find.byType(ContextBar), findsNothing, reason: 'it never started: no context bar (the healthy seat has no reading either)');
    expect(find.widgetWithText(OutlinedButton, 'Retry'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Retry'));
    await tester.pump();
    expect(posts.single.$1, '/api/seat/launch/core-qa%40crew');
    expect(posts.single.$2, containsPair('fresh', true));
    expect(posts.single.$2.containsKey('stop'), isFalse);
    expect(tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Retry')).onPressed, isNull, reason: 'waits for the next poll');
    await tester.tap(find.widgetWithText(OutlinedButton, 'Retry'), warnIfMissed: false);
    await tester.pump();
    expect(posts, hasLength(1), reason: 'a second tap sends nothing');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
