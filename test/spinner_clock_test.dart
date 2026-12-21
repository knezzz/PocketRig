import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/status_shape.dart';
import 'package:pocket_rig/ui/theme.dart';

void main() {
  setUp(() => animateStatusSpinners = true);
  tearDown(() => animateStatusSpinners = false);

  Finder ring(Key k) => find.descendant(of: find.byKey(k), matching: find.byType(CustomPaint)).first;

  /// The ring is drawn turned by the clock's step: every spinner by the same one; a still one not turned at all.
  void expectTurned(Key k, {required bool turned}) {
    final step = debugSpinStep();
    expect(step, isNot(0));
    if (turned) {
      expect(ring(k), paints..rotate(angle: 2 * 3.141592653589793 * step / 24));
    } else {
      expect(ring(k), isNot(paints..rotate()));
    }
  }

  testWidgets('every spinner turns by one clock (the same angle in the same frame); one under a tab with tickers off stands still', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(extensions: const [Tokens.light]),
      home: const Column(children: [
        StatusShape(Status.working, key: ValueKey('a'), size: 20),
        StatusShape(Status.working, key: ValueKey('b'), size: 20),
        TickerMode(enabled: false, child: StatusShape(Status.working, key: ValueKey('hidden'), size: 20)),
      ]),
    ));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expectTurned(const ValueKey('a'), turned: true);
    expectTurned(const ValueKey('b'), turned: true);
    expectTurned(const ValueKey('hidden'), turned: false);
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
    expectTurned(const ValueKey('s'), turned: false);
    await tester.pumpWidget(tree(true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expectTurned(const ValueKey('s'), turned: true);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a clock step rebuilds nothing: 7 steps of turning builds neither the rows above nor the spinners, only repaints their layers', (tester) async {
    var rowBuilds = 0;
    final rebuilt = <String, int>{};
    debugPrintRebuildDirtyWidgets = true;
    debugOnRebuildDirtyWidget = (e, builtOnce) => rebuilt[e.widget.runtimeType.toString()] = (rebuilt[e.widget.runtimeType.toString()] ?? 0) + 1;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(extensions: const [Tokens.light]),
      home: Scaffold(body: ListView(children: [
        for (var i = 0; i < 5; i++)
          Builder(builder: (context) {
            rowBuilds++;
            return const ListTile(leading: StatusShape(Status.working, size: 20), title: Text('agent'));
          }),
      ])),
    ));
    await tester.pump();
    final firstRows = rowBuilds;
    rebuilt.clear();
    final start = debugSpinStep();
    for (var i = 0; i < 7; i++) {
      await tester.pump(const Duration(milliseconds: 84));
    }
    expect(debugSpinStep(), isNot(start), reason: 'the clock ran');
    debugPrintRebuildDirtyWidgets = false; // the binding checks they are unset when a test ends
    debugOnRebuildDirtyWidget = null;
    expect(rowBuilds, firstRows, reason: 'no row is rebuilt by a step');
    // (Focus scopes settle on the first frames; nothing of the rows or the spinners is rebuilt.)
    for (final name in ['StatusShape', '_Spinner', 'ListTile', 'Builder', 'ListView', 'ValueListenableBuilder<int>', 'CustomPaint', 'RepaintBoundary']) {
      expect(rebuilt.containsKey(name), isFalse, reason: '$name was rebuilt by a clock step: $rebuilt');
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
