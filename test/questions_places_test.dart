import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart' show fleet;
import 'package:pocket_rig/models.dart' show SeatState;
import 'package:pocket_rig/ui/chat_screen.dart';
import 'package:pocket_rig/ui/questions_tab.dart' show SeatAsks;
import 'package:pocket_rig/ui/rig/seat_sheet.dart' show SeatSheetBody;
import 'package:pocket_rig/ui/status_shape.dart';
import 'package:pocket_rig/ui/theme.dart' show animateStatusSpinners;

import 'golden/fixtures.dart';

// Where an agent's open asks show outside its Questions tab (dev-design's live check of the tab).

/// An ask [asker] sent the person, open in their Needs you feed.
Map<String, Object?> _ask(String asker) => {
      'id': 'queue:ask-1',
      'kind': 'action',
      'recipient': 'person@external',
      'answer': {'verb': 'answer', 'actorSession': 'person@external'},
      'asker': asker,
      'humanQuestions': [
        {
          'id': 'go',
          'question': 'Ship 2.4 today?',
          'options': [
            {'id': 'y', 'label': 'Yes'}
          ]
        }
      ],
      'humanAnswers': {},
      'summary': 'Release 2.4',
      'at': '2026-12-13T19:30:00.000Z',
    };

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUp(() {
    animateStatusSpinners = false;
    SeatAsks.reset();
  });

  testWidgets('phone: the Questions pill leads the chat\'s own pills, not only the panels strip', (tester) async {
    final store = await installFakes();
    extraAttention = [_ask('lead@conveyor')];
    fleet.sync(store.hosts);
    await fleet.feedFor(homelab).refresh();
    await tester.pumpWidget(MaterialApp(
        home: phone(store, ChatScreen(rigName: 'conveyor', seat: seatFromFixture('r-conveyor', 'lead'), asChat: true))));
    await _settle(tester);
    final row = find.byType(SessionPills);
    expect(find.descendant(of: row, matching: find.text('3 files')), findsOneWidget, reason: 'the chat has its own pills');
    final q = find.descendant(of: row, matching: find.textContaining(RegExp(r'^\d+ questions?$')));
    expect(q, findsOneWidget);
    expect(tester.getTopLeft(q).dx, lessThan(tester.getTopLeft(find.text('3 files')).dx), reason: 'first in the row');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Agent details of an idle agent with an open ask: Needs you, and the Questions card says how many wait', (tester) async {
    final store = await installFakes();
    final docs = seatFromFixture('r-pair', 'lead'); // idle, on homelab
    expect(docs.state, SeatState.idle);
    extraAttention = [_ask(docs.sessionName!)];
    fleet.sync(store.hosts); // the shell's job: no screen here starts the feed
    await fleet.feedFor(homelab).refresh(); // it may have read the asks before this one was added
    await tester.pumpWidget(MaterialApp(home: phone(store, ChatScreen(rigName: 'implementation-pair', seat: docs, asChat: true))));
    await _settle(tester);
    await tester.tap(find.byTooltip('Menu'));
    await _settle(tester);
    await tester.tap(find.text('Agent details'));
    await _settle(tester);
    final sheet = find.byType(SeatSheetBody);
    await tester.scrollUntilVisible(find.textContaining('1 waiting for you'), 200, scrollable: find.descendant(of: sheet, matching: find.byType(Scrollable)).first);
    expect(find.descendant(of: sheet, matching: find.textContaining('1 waiting for you')), findsOneWidget);
    expect(
        find.descendant(of: sheet, matching: find.byWidgetPredicate((w) => w is StatusShape && w.status == Status.needsYou)),
        findsWidgets,
        reason: 'the header mark too');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
