import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/tab_strip.dart';
import 'package:pocket_rig/ui/theme.dart';

void main() {
  final labels = [for (var i = 0; i < 8; i++) 'Tab $i'];
  Widget strip(int selected, {double width = 240}) => MaterialApp(
      theme: buildTheme(Tokens.light, Brightness.light),
      home: Scaffold(
          body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                  width: width,
                  child: TabStrip<int>(values: [for (var i = 0; i < 8; i++) i], labels: labels, selected: selected, onChanged: (_) {})))));

  testWidgets('a strip wider than its room fades at the edge it goes on past, and scrolls the selected tab into view', (tester) async {
    await tester.pumpWidget(strip(0));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('tabs-more-after')), findsOneWidget, reason: 'more tabs to the right');
    expect(find.byKey(const ValueKey('tabs-more-before')), findsNothing);
    expect(find.byIcon(Icons.chevron_right), findsOneWidget, reason: 'a chevron in its own slot');

    await tester.pumpWidget(strip(7));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Tab 7')).right, lessThanOrEqualTo(240), reason: 'the selected tab is on screen');
    expect(find.byKey(const ValueKey('tabs-more-before')), findsOneWidget, reason: 'tabs hidden to the left');
    expect(find.byKey(const ValueKey('tabs-more-after')), findsNothing);
  });

  testWidgets('a selected tab already in view leaves the strip at its start; one past the edge scrolls only as far as it needs', (tester) async {
    Widget board(double w) => MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        home: Scaffold(
            body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                    width: w,
                    child: TabStrip<int>(
                        values: const [0, 1, 2, 3],
                        labels: const ['To do 12', 'In progress 5', 'Waiting 2', 'Done today 9'],
                        selected: 2,
                        onChanged: (_) {})))));
    await tester.pumpWidget(board(390));
    await tester.pump();
    await tester.pump();
    expect(tester.getRect(find.text('To do 12')).left, 14 + 20, reason: 'Waiting is in view at 390: the first tab keeps its place, after the 20 px slot');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(board(320));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Waiting 2')).right, lessThanOrEqualTo(320), reason: 'past the edge at 320: scrolled in');
    final chev = tester.getRect(find.byKey(const ValueKey('tabs-more-after')));
    expect(tester.getRect(find.byType(SingleChildScrollView)).right, lessThanOrEqualTo(chev.left), reason: 'the tabs scroll inside the rest, clipped before the chevron');
    final view = tester.getRect(find.byType(SingleChildScrollView));
    for (final t in ['To do 12', 'In progress 5', 'Waiting 2', 'Done today 9']) {
      final r = tester.getRect(find.text(t, skipOffstage: false));
      expect(r.left < view.left && r.right > view.left, isFalse, reason: '$t is not cut at the left edge: no sliver beside the slot');
    }
  });

  testWidgets('a mouse-only user reaches the last tab by the chevron; its hit area is 44 wide and it is a labelled button', (tester) async {
    int? picked;
    await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        home: Scaffold(
            body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                    width: 240,
                    child: TabStrip<int>(values: [for (var i = 0; i < 8; i++) i], labels: labels, selected: 0, onChanged: (i) => picked = i))))));
    await tester.pumpAndSettle();
    final after = find.byKey(const ValueKey('tabs-more-after'));
    final hit = find.ancestor(of: after, matching: find.byType(GestureDetector)).first;
    expect(tester.getSize(hit).width, greaterThanOrEqualTo(44), reason: 'the designer\'s 44 px rule');
    final handle = tester.ensureSemantics();
    expect(find.bySemanticsLabel('More tabs'), findsOneWidget);
    expect(tester.getSemantics(find.bySemanticsLabel('More tabs')).getSemanticsData().hasAction(SemanticsAction.tap), isTrue,
        reason: 'a screen reader can tap it');
    handle.dispose();
    for (var i = 0; i < 10 && after.evaluate().isNotEmpty; i++) {
      await tester.tap(after);
      await tester.pumpAndSettle();
    }
    expect(after, findsNothing, reason: 'the chevrons took it to the end');
    await tester.tap(find.text('Tab 7'));
    expect(picked, 7, reason: 'the last tab, reached with taps alone');
  });

  testWidgets('slotInset: a strip that runs edge to edge keeps its chevrons off the edge, where a page margin would put them', (tester) async {
    Widget s(double inset) => MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        home: Scaffold(
            body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                    width: 240,
                    child: TabStrip<int>(
                        values: [for (var i = 0; i < 8; i++) i], labels: labels, selected: 7, slotInset: inset, onChanged: (_) {})))));
    await tester.pumpWidget(s(20));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(const ValueKey('tabs-more-before'))).left, greaterThanOrEqualTo(20), reason: 'inset from the edge');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(s(0));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(const ValueKey('tabs-more-before'))).left, lessThan(10), reason: 'no inset: at the edge');
  });

  testWidgets('tabs that fit show no fade', (tester) async {
    await tester.pumpWidget(strip(0, width: 900));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('tabs-more-after')), findsNothing);
    expect(find.byKey(const ValueKey('tabs-more-before')), findsNothing);
  });
}
