import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/focus_ring.dart';
import 'package:pocket_rig/ui/theme.dart';

void main() {
  RRect? ring(WidgetTester tester) => (tester
          .widget<CustomPaint>(find.byWidgetPredicate((w) => w is CustomPaint && w.foregroundPainter is FocusRingPainter))
          .foregroundPainter as FocusRingPainter)
      .ring
      .value;

  Future<void> pump(WidgetTester tester) => tester.pumpWidget(MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        builder: (_, child) => FocusRing(child: child!),
        home: Scaffold(
          body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // A tile with a chip in it, as the team tiles are.
            SizedBox(
              width: 300,
              height: 100,
              child: Material(
                child: InkWell(
                  onTap: () {},
                  child: Align(
                    alignment: Alignment.bottomLeft,
                    child: Material(
                      shape: const StadiumBorder(),
                      child: InkWell(onTap: () {}, child: const SizedBox(width: 60, height: 28, child: Text('chip'))),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 300, child: TextField()),
          ]),
        ),
      ));

  Future<void> tab(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.pump();
  }

  testWidgets('Tab rings the focused widget at its own size and shape; a pointer press takes the ring away', (tester) async {
    await pump(tester);
    expect(ring(tester), isNull, reason: 'nothing before a key');
    await tab(tester); // the tile
    expect(ring(tester)!.outerRect, const Rect.fromLTWH(1, 1, 298, 98));
    await tab(tester); // the chip: ringed alone, a pill
    final chip = tester.getRect(find.ancestor(of: find.text('chip'), matching: find.byType(InkWell)).first);
    expect(ring(tester)!.outerRect, chip.deflate(1));
    expect(ring(tester)!.tlRadiusX, chip.height / 2 - 1);

    await tester.tapAt(const Offset(600, 500));
    await tester.pump();
    await tester.pump();
    expect(ring(tester), isNull);
  });

  testWidgets('a text field has its own mark, and typing rings nothing', (tester) async {
    await pump(tester);
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    await tester.pump();
    expect(ring(tester), isNull);
  });

  test('the theme has no focus fill left to fill a tile with', () {
    for (final t in [buildTheme(Tokens.light, Brightness.light), buildTheme(Tokens.dark, Brightness.dark)]) {
      expect(t.focusColor, Colors.transparent);
    }
  });
}
