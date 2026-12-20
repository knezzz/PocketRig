import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/status_shape.dart';
import 'package:pocket_rig/ui/theme.dart';

void main() {
  setUp(() => animateStatusSpinners = true);
  tearDown(() => animateStatusSpinners = false);

  /// 1 when the ring is still (0 degrees), less when it has turned.
  double angle(WidgetTester tester, Key k) =>
      tester.widget<Transform>(find.descendant(of: find.byKey(k), matching: find.byType(Transform))).transform.getRotation().row0.x; // cos: 1 only when still

  testWidgets('every spinner turns by one clock (same angle in the same frame); one under a tab with tickers off stands still', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(extensions: const [Tokens.light]),
      home: Column(children: [
        const StatusShape(Status.working, key: ValueKey('a'), size: 20),
        const StatusShape(Status.working, key: ValueKey('b'), size: 20),
        TickerMode(enabled: false, child: const StatusShape(Status.working, key: ValueKey('hidden'), size: 20)),
      ]),
    ));
    await tester.pump(const Duration(milliseconds: 500));
    expect(angle(tester, const ValueKey('a')), isNot(1));
    expect(angle(tester, const ValueKey('a')), angle(tester, const ValueKey('b')));
    expect(angle(tester, const ValueKey('hidden')), 1);
    // The hidden one starts when its tab is shown, and the clock stops when none turn (no timer left behind).
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a spinner stops when its tab hides and turns again when it shows', (tester) async {
    Widget tree(bool on) => MaterialApp(
          theme: ThemeData(extensions: const [Tokens.light]),
          home: TickerMode(enabled: on, child: const StatusShape(Status.working, key: ValueKey('s'), size: 20)),
        );
    await tester.pumpWidget(tree(true));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpWidget(tree(false));
    await tester.pump();
    expect(angle(tester, const ValueKey('s')), 1);
    await tester.pumpWidget(tree(true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(angle(tester, const ValueKey('s')), isNot(1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
