import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/desktop_shell.dart' show AppShell;
import 'package:pocket_rig/ui/needs_you_banner.dart' show inboxRequests;
import 'package:pocket_rig/ui/kit.dart' show AgentRow, labelFor;
import 'package:pocket_rig/ui/status_shape.dart';
import 'package:pocket_rig/ui/rigs_home.dart';

import 'desktop_test.dart' show pumpDesktop;
import 'golden/fixtures.dart';

void main() {
  final now = DateTime(2026, 11, 23, 12);

  Seat seat(String activity, {DateTime? at, String status = 'running'}) => Seat(
      rigId: 'r', logicalId: 'a', runtime: 'claude-code', sessionName: 'a@r', activity: activity, lastActivityAt: at, sessionStatus: status);

  test('a seat\'s tier: needs you, working, shell, idle; stopped counts as idle', () {
    expect(seatTier(Seat(rigId: 'r', logicalId: 'a', needsInput: true)), 0);
    expect(seatTier(seat('working')), 1);
    expect(seatTier(seat('idle-at-prompt')), 3);
  });

  test('an idle agent keeps its row whatever its last activity (no clock folds it); only a stopped one folds', () {
    expect(seatVisible(seat('idle-at-prompt', at: now.subtract(const Duration(hours: 5)))), isTrue);
    expect(seatVisible(seat('idle-at-prompt')), isTrue);
    expect(seatVisible(seat('working', at: now.subtract(const Duration(hours: 3)))), isTrue);
    expect(seatVisible(Seat(rigId: 'r', logicalId: 'a', runtime: 'claude-code', sessionName: 'a@r', intentionallyStopped: true, lastActivityAt: now)),
        isFalse, reason: 'a stopped agent of a running rig folds');
  });

  testWidgets('with nothing running the home says so, with New rig and New agent, and points to Projects', (tester) async {
    final store = await installFakes();
    AppShell.debugStartOnTeams = true;
    OpenRigClient.factory = (h) => OpenRigClient(h,
        httpClient: MockClient((req) async => http.Response(req.url.path.startsWith('/api/discovery') ? jsonEncode({'sessions': []}) : '[]', 200)),
        eventSource: ({rigId, replay, lastEventId}) => const Stream.empty());
    await pumpDesktop(tester, store);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final home = find.byKey(const ValueKey('rigs-cards'));
    expect(find.descendant(of: home, matching: find.text('Nothing is running')), findsOneWidget);
    expect(find.descendant(of: home, matching: find.text('New team')), findsOneWidget);
    expect(find.descendant(of: home, matching: find.text('New agent')), findsOneWidget);
    expect(find.descendant(of: home, matching: find.textContaining('under their computer')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('on a phone the home has the "N need you · Answer ›" strip and no Inbox column', (tester) async {
    final store = await installFakes();
    AppShell.debugStartOnTeams = true;
    await tester.pumpWidget(MaterialApp(home: phone(store, const RigsHome())));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.textContaining('need you'), findsOneWidget);
    expect(find.textContaining('Needs you · '), findsNothing, reason: 'the column is for a wide window');
    final before = inboxRequests.value;
    await tester.tap(find.textContaining('need you'));
    await tester.pump();
    expect(inboxRequests.value, before + 1, reason: 'Answer › asks the shell for Needs you');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a host that goes offline: its last lists do not count in the "need you" strip', (tester) async {
    final store = await installFakes();
    AppShell.debugStartOnTeams = true;
    await tester.pumpWidget(MaterialApp(home: phone(store, const RigsHome())));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.textContaining('need you'), findsOneWidget);
    homelabDown = true;
    await fleet.feedFor(homelab).refresh();
    await tester.pump(const Duration(seconds: 1));
    expect(fleet.feedFor(homelab).rigs, isNotEmpty, reason: 'the failed poll kept the last lists (the case)');
    expect(find.textContaining('need you'), findsNothing, reason: 'nothing live needs you');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  test('an agent waiting on a shell is tier 2 and is never folded into +N idle, however old its last activity; it reads Working', () {
    final waiting = Seat(rigId: 'r', logicalId: 'a', runtime: 'claude-code', sessionName: 'a@r', activity: 'idle-at-prompt', lastActivityAt: now.subtract(const Duration(hours: 5)))
      ..waitingSubagents = 1;
    expect(waiting.state, SeatState.shell);
    expect(seatTier(waiting), 2);
    expect(seatVisible(waiting), isTrue, reason: 'shown, not folded');
    expect(labelFor(SeatState.shell), 'Working');
  });

  testWidgets('a row without a context reading keeps the right column, so its age lines up with the rows that have one',
      (tester) async {
    final store = await installFakes();
    await tester.pumpWidget(MaterialApp(
        home: phone(
            store,
            const Column(children: [
              Material(child: AgentRow(name: 'with', status: Status.working, age: 'now', context: 40)),
              Material(child: AgentRow(name: 'without', status: Status.working, age: 'now')),
            ]))));
    await tester.pump();
    final ages = find.text('now');
    expect(ages, findsNWidgets(2), reason: 'both rows show their age');
    expect(tester.getTopRight(ages.at(0)).dx, tester.getTopRight(ages.at(1)).dx, reason: 'in one column');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('agents outside a rig all keep a row, idle and old ones too, in name order: no clock folds one away', (tester) async {
    final store = await installFakes();
    AppShell.debugStartOnTeams = true;
    showLoose = true;
    await pumpDesktop(tester, store, width: 1100);
    for (var i = 0; i < 5 && find.text('scratch').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final card = find.byKey(const ValueKey('rigs-cards'));
    expect(find.descendant(of: card, matching: find.text('scratch')), findsOneWidget);
    final idle = find.descendant(of: card, matching: find.text('codex-fix'));
    expect(idle, findsOneWidget, reason: 'idle and old, still listed');
    expect(find.descendant(of: card, matching: find.text('+1 idle agent')), findsNothing);
    // By name: codex-fix before scratch, though scratch needs you.
    expect(tester.getTopLeft(idle).dy, lessThan(tester.getTopLeft(find.descendant(of: card, matching: find.text('scratch'))).dy));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('an offline computer is a quiet row with Retry', (tester) async {
    final store = await installFakes();
    AppShell.debugStartOnTeams = true;
    // homelab (first in the list) cannot be reached; macbook answers (an empty daemon).
    OpenRigClient.factory = (h) => OpenRigClient(h,
        httpClient: MockClient((req) async {
          if (h.id == homelab.id) throw Exception('connection refused');
          return http.Response(req.url.path.startsWith('/api/discovery') ? jsonEncode({'sessions': []}) : '[]', 200);
        }),
        eventSource: ({rigId, replay, lastEventId}) => const Stream.empty());
    await pumpDesktop(tester, store, width: 1100);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final card = find.byKey(const ValueKey('rigs-cards'));
    expect(find.descendant(of: card, matching: find.textContaining('is offline')), findsOneWidget);
    // The sidebar does the same.
    final side = find.ancestor(of: find.text('Add project folder'), matching: find.byType(ListView));
    final sideMac = find.descendant(of: side, matching: find.text('macbook'));
    final sideLab = find.descendant(of: side, matching: find.text('homelab'));
    expect(tester.getTopLeft(sideMac).dy, lessThan(tester.getTopLeft(sideLab).dy), reason: 'the sidebar lists the live computer first too');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
  });
}
