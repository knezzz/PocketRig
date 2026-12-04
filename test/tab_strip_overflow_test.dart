import 'package:flutter/material.dart';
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

    await tester.pumpWidget(strip(7));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(tester.getRect(find.text('Tab 7')).right, lessThanOrEqualTo(240), reason: 'the selected tab is on screen');
    expect(find.byKey(const ValueKey('tabs-more-before')), findsOneWidget, reason: 'tabs hidden to the left');
    expect(find.byKey(const ValueKey('tabs-more-after')), findsNothing);
  });

  testWidgets('tabs that fit show no fade', (tester) async {
    await tester.pumpWidget(strip(0, width: 900));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('tabs-more-after')), findsNothing);
    expect(find.byKey(const ValueKey('tabs-more-before')), findsNothing);
  });
}
