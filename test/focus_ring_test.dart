import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/focus_ring.dart';
import 'package:pocket_rig/ui/kit.dart';
import 'package:pocket_rig/ui/theme.dart';

void main() {
  Ring? painted(WidgetTester tester) => (tester
          .widget<CustomPaint>(find.byWidgetPredicate((w) => w is CustomPaint && w.foregroundPainter is FocusRingPainter))
          .foregroundPainter as FocusRingPainter)
      .ring
      .value;
  RRect? ring(WidgetTester tester) => painted(tester)?.$1;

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

  testWidgets('Enter or Space moving the focus shows the ring, as Tab does', (tester) async {
    final next = FocusNode();
    addTearDown(next.dispose);
    await tester.pumpWidget(MaterialApp(
      builder: (_, child) => FocusRing(child: child!),
      home: Scaffold(
        body: Column(children: [
          TextButton(autofocus: true, onPressed: () => next.requestFocus(), child: const Text('first')),
          TextButton(focusNode: next, onPressed: () {}, child: const Text('second')),
        ]),
      ),
    ));
    await tester.pump();
    expect(ring(tester), isNull, reason: 'autofocus alone is not the keyboard');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();
    expect(next.hasPrimaryFocus, isTrue);
    expect(ring(tester)!.outerRect, next.rect.deflate(1));
  });

  testWidgets('arrows in a text field turn nothing on: a key holder that then takes the focus is not ringed, nor is it after Tab',
      (tester) async {
    final holder = FocusNode();
    addTearDown(holder.dispose);
    await tester.pumpWidget(MaterialApp(
      builder: (_, child) => FocusRing(child: child!),
      home: Scaffold(
        body: Column(children: [
          const TextField(),
          // As the permission dock and a confirm dialog hold their keys.
          Focus(focusNode: holder, child: const SizedBox(width: 300, height: 100)),
        ]),
      ),
    ));
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    holder.requestFocus();
    await tester.pump();
    await tester.pump();
    expect(ring(tester), isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown); // a real keyboard move, still not a thing to activate
    await tester.pump();
    await tester.pump();
    expect(ring(tester), isNull);
  });

  testWidgets('the ring is cut to every list it is in, not just the nearest', (tester) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    await tester.pumpWidget(MaterialApp(
      builder: (_, child) => FocusRing(child: child!),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 200,
            height: 60,
            child: ListView(children: [
              SizedBox(
                height: 100,
                child: ListView(scrollDirection: Axis.horizontal, children: [
                  TextButton(focusNode: node, onPressed: () {}, child: const SizedBox(width: 80, height: 100)),
                ]),
              ),
            ]),
          ),
        ),
      ),
    ));
    node.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    await tester.pump();
    expect(ring(tester)!.outerRect.bottom, 59, reason: 'the outer list ends at 60');
  });

  testWidgets('Tab out of a text field rings what it lands on', (tester) async {
    final button = FocusNode();
    addTearDown(button.dispose);
    await tester.pumpWidget(MaterialApp(
      builder: (_, child) => FocusRing(child: child!),
      home: Scaffold(
        body: Column(children: [const TextField(), TextButton(focusNode: button, onPressed: () {}, child: const Text('Send'))]),
      ),
    ));
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'hello');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tab(tester);
    expect(button.hasPrimaryFocus, isTrue);
    expect(ring(tester)!.outerRect, button.rect.deflate(1));
  });

  testWidgets('the segmented control takes Tab, picks with Enter and Space, and moves with left and right', (tester) async {
    var picked = 'Agent';
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Tokens.dark, Brightness.dark),
      builder: (_, child) => FocusRing(child: child!),
      home: Scaffold(
        body: StatefulBuilder(
          builder: (_, set) => Segmented<String>(
              values: const ['Agent', 'Shell', 'Team'], labels: const ['Agent', 'Shell', 'Team'], selected: picked, onChanged: (v) => set(() => picked = v)),
        ),
      ),
    ));
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    await tab(tester);
    await tab(tester);
    expect(ring(tester), isNotNull);
    await press(LogicalKeyboardKey.enter);
    expect(picked, 'Shell');
    await press(LogicalKeyboardKey.arrowRight);
    expect(picked, 'Team');
    await press(LogicalKeyboardKey.arrowRight); // the end stays put
    await press(LogicalKeyboardKey.arrowLeft);
    await press(LogicalKeyboardKey.arrowLeft);
    expect(picked, 'Agent');
    await tab(tester);
    await press(LogicalKeyboardKey.space);
    expect(picked, 'Shell', reason: 'the arrows moved the focus too');
  });

  test('a focused or hovered switch that is on keeps a knob its track does not swallow', () {
    for (final (k, b) in [(Tokens.dark, Brightness.dark), (Tokens.light, Brightness.light)]) {
      final theme = buildTheme(k, b);
      for (final extra in [<WidgetState>{}, {WidgetState.focused}, {WidgetState.hovered}]) {
        final knob = theme.switchTheme.thumbColor!.resolve({WidgetState.selected, ...extra});
        expect(knob, theme.colorScheme.onPrimary);
        expect(knob, isNot(theme.colorScheme.primary));
      }
    }
  });

  test('a Focus that only holds keys is never a Tab stop', () {
    final bare = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final src = f.readAsStringSync();
      for (final m in RegExp(r'(?<![\w.])Focus\(').allMatches(src)) {
        if (!src.substring(m.start, (m.start + 160).clamp(0, src.length)).contains('skipTraversal: true')) {
          bare.add('${f.path}:${'\n'.allMatches(src.substring(0, m.start)).length + 1}');
        }
      }
    }
    expect(bare, isEmpty);
  });

  testWidgets('a ring the fill would swallow stands outside it; elsewhere it is inside', (tester) async {
    for (final (k, b) in [(Tokens.dark, Brightness.dark), (Tokens.light, Brightness.light)]) {
      final filled = FocusNode(), red = FocusNode(), text = FocusNode();
      addTearDown(filled.dispose);
      addTearDown(red.dispose);
      addTearDown(text.dispose);
      await tester.pumpWidget(MaterialApp(
        key: ValueKey(b),
        theme: buildTheme(k, b),
        builder: (_, child) => FocusRing(child: child!),
        home: Scaffold(
          body: Column(children: [
            FilledButton(focusNode: filled, onPressed: () {}, child: const Text('Start shell')),
            FilledButton(focusNode: red, style: FilledButton.styleFrom(backgroundColor: k.removed), onPressed: () {}, child: const Text('Delete')),
            TextButton(focusNode: text, onPressed: () {}, child: const Text('Shell in ~')),
          ]),
        ),
      ));
      for (final (node, outside) in [(filled, true), (red, true), (text, false)]) {
        await tab(tester);
        expect(node.hasPrimaryFocus, isTrue);
        expect(painted(tester)!.$2, outside, reason: '$b');
        expect(ring(tester)!.outerRect, outside ? node.rect.inflate(3) : node.rect.deflate(1));
      }
    }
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
