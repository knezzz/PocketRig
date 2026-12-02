import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/animated_cards.dart';
import 'package:pocket_rig/ui/theme.dart';

/// Cards that arrive grow in and cards that go fold away (size and a fade), and the ones around them move with them.
void main() {
  Widget card(String k) => SizedBox(key: ValueKey('c$k'), height: 100, child: Text(k));
  Widget host(List<String> keys) => MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: AnimatedCards(cards: [for (final k in keys) (k, card(k))]))));
  double top(WidgetTester tester, String k) => tester.getTopLeft(find.text(k)).dy;
  double opacityOf(WidgetTester tester, String k) =>
      tester.widget<AnimatedOpacity>(find.ancestor(of: find.text(k), matching: find.byType(AnimatedOpacity)).first).opacity;

  testWidgets('the first cards are simply there; a new card grows in (size and fade), the ones after it move down with it', (tester) async {
    await tester.pumpWidget(host(['a', 'b']));
    expect(top(tester, 'b'), 100, reason: 'history: no entrance');
    await tester.pumpWidget(host(['a', 'n', 'b']));
    await tester.pump(); // built shut
    await tester.pump(); // opens
    await tester.pump(); // the clock starts
    await tester.pump(const Duration(milliseconds: 60));
    final mid = top(tester, 'b');
    expect(mid, inExclusiveRange(100, 200), reason: 'b is on its way down, not jumped: $mid');
    expect(opacityOf(tester, 'n'), 1, reason: 'fading in towards 1');
    await tester.pump(const Duration(milliseconds: 400));
    expect(top(tester, 'b'), 200);
  });

  testWidgets('a card that goes folds away (still there, partly, mid-way), the card after it moves up with it, then it is gone', (tester) async {
    await tester.pumpWidget(host(['a', 'x', 'b']));
    await tester.pumpWidget(host(['a', 'b']));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('x'), findsOneWidget, reason: 'leaving, not gone in a frame');
    expect(opacityOf(tester, 'x'), 0, reason: 'fading out');
    final mid = top(tester, 'b');
    expect(mid, inExclusiveRange(100, 200), reason: 'b is moving up, not jumped: $mid');
    await tester.pump(kMotionOut + const Duration(milliseconds: 100));
    expect(top(tester, 'b'), 100);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('x'), findsNothing);
  });

  testWidgets('interruptible: a card that comes back while it leaves grows again', (tester) async {
    await tester.pumpWidget(host(['a', 'x']));
    await tester.pumpWidget(host(['a']));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpWidget(host(['a', 'x']));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('x'), findsOneWidget);
    expect(top(tester, 'x'), 100);
    expect(opacityOf(tester, 'x'), 1);
  });

  testWidgets('reduced motion: arrivals and departures are instant', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(host(['a']));
    await tester.pumpWidget(host(['a', 'n']));
    await tester.pump();
    await tester.pump();
    expect(top(tester, 'n'), 100);
    await tester.pumpWidget(host(['a']));
    await tester.pump();
    await tester.pump();
    expect(find.text('n'), findsNothing);
  });

  testWidgets('a card that is leaving takes no taps (a second click on its Allow would answer the next prompt)', (tester) async {
    var taps = 0;
    Widget tappable(String k) => GestureDetector(key: ValueKey('t$k'), behavior: HitTestBehavior.opaque, onTap: () => taps++, child: SizedBox(height: 100, child: Text(k)));
    Widget h(List<String> keys) => MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: AnimatedCards(cards: [for (final k in keys) (k, tappable(k))]))));
    await tester.pumpWidget(h(['a', 'x']));
    await tester.tap(find.text('x'));
    expect(taps, 1, reason: 'a card on show takes taps');
    await tester.pumpWidget(h(['a']));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text('x'), findsOneWidget, reason: 'still on screen, folding');
    // Where the card still shows (its top: the clip is shrinking), not its centre.
    await tester.tapAt(tester.getTopLeft(find.text('x')) + const Offset(3, 3));
    expect(taps, 1, reason: 'a tap during the fold does nothing');
    await tester.pump(const Duration(seconds: 1));
  });
}
