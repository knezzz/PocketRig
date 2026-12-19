import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/kit.dart' show RowTile, SectionLabel;
import 'package:pocket_rig/ui/recent_screen.dart';
import 'package:pocket_rig/ui/rig/rig_chat.dart';

import 'golden/fixtures.dart';

void main() {
  testWidgets("the Inbox's section labels are the kit label, as on every other page", (tester) async {
    final store = await installFakes();
    tester.view.physicalSize = const Size(390, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppScope(store: store, child: MaterialApp(home: phone(store, const RecentScreen(), root: true))));
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Needs you'), findsWidgets);
    expect(find.text('3 things are waiting. Each stays where it is until you answer.'), findsOneWidget, reason: 'the page says how many wait: no second label over the cards');
    expect(find.widgetWithText(SectionLabel, 'Task changes'), findsOneWidget);
    expect(find.text('Handoffs'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Task changes: a task that just finished is the first line, with its state word, age, agent and team', (tester) async {
    final store = await installFakes();
    queueAdded.add({
      'qitemId': 'q-old-done',
      'summary': 'Long ago created, now finished',
      'state': 'done',
      'sourceSession': 'lead@conveyor',
      'destinationSession': 'impl@conveyor',
      'tsCreated': DateTime.now().subtract(const Duration(days: 30)).toIso8601String(),
      'tsUpdated': DateTime.now().toIso8601String(),
    });
    tester.view.physicalSize = const Size(390, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppScope(store: store, child: MaterialApp(home: phone(store, const RecentScreen(), root: true))));
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final first = find.text('Long ago created, now finished');
    expect(first, findsOneWidget);
    final heading = tester.getTopLeft(find.text('Task changes')).dy;
    final n = find.byType(RowTile).evaluate().length;
    int? top;
    for (var i = 0; i < n; i++) {
      final y = tester.getTopLeft(find.byType(RowTile).at(i)).dy;
      if (y > heading && (top == null || y < tester.getTopLeft(find.byType(RowTile).at(top)).dy)) top = i;
    }
    expect(top, isNotNull);
    expect(find.descendant(of: find.byType(RowTile).at(top!), matching: first), findsOneWidget, reason: 'newest change first, not newest creation');
    final line = tester.widgetList<Text>(find.byType(Text)).firstWhere((t) => t.textSpan?.toPlainText().startsWith('done · now · impl · conveyor') ?? false);
    expect(line, isNotNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a handoff with an unknown sender shows only where it went, with its age', (tester) async {
    final item = QueueItem(
        id: 'q', summary: 'Slice 3', state: 'pending', destinationSession: 'impl@conveyor', updated: DateTime.now().subtract(const Duration(minutes: 2)));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: RigChatMessage(item: item, onTap: () {}, withRigs: true))));
    expect(find.textContaining('someone'), findsNothing);
    expect(find.textContaining('→'), findsNothing);
    expect(find.textContaining('impl@conveyor'), findsOneWidget);
    expect(find.textContaining('2m'), findsOneWidget, reason: 'the age, as on the Needs-you cards');
    // A known sender is named as before.
    final from = QueueItem(id: 'q2', summary: 's', state: 'pending', sourceSession: 'lead@conveyor', destinationSession: 'impl@conveyor');
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: RigChatMessage(item: from, onTap: () {}, withRigs: true))));
    expect(find.textContaining('lead@conveyor'), findsOneWidget);
  });
}
