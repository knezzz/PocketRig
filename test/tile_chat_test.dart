import 'package:pocket_rig/ui/status_shape.dart' show Status;
import 'package:desktop_drop/desktop_drop.dart' show DropTarget;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/terminal/transport.dart';
import 'package:pocket_rig/ui/agent_view_switch.dart' show AgentView;
import 'package:pocket_rig/ui/agent_header.dart' show AgentHeader;
import 'package:pocket_rig/ui/chat/composer.dart' show Composer;
import 'package:pocket_rig/ui/chat_screen.dart' show ChatPage;
import 'package:pocket_rig/ui/desktop_menu.dart' show trackMenuAnchor;
import 'package:pocket_rig/ui/tile_views.dart';
import 'package:pocket_rig/ui/theme.dart' show Tokens;
import 'package:pocket_rig/ui/tiles_screen.dart';
import 'package:xterm/xterm.dart';

import 'golden/fixtures.dart';

/// The Mac's tiles, option B: a 28 px bar with the Terminal | Chat toggle for Claude agents, and a chat in the tile.
void main() {
  Future<(Seat, Seat?)> open(WidgetTester tester, {List<String>? typed}) async {
    final store = await installFakes();
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    tileViewsFile = () async => null;
    tileViews.value = const {};
    debugOpenTerminal = (h, t) async => typed == null ? FakeTerminal('view') : _Typing(typed);
    final rig = rigFromFixture('r-conveyor');
    final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: phone(store, TilesScreen(rig: rig, seats: seats, projectName: 'app'))));
    await tester.pump(const Duration(milliseconds: 300));
    final tiled = seats.where(TilesScreen.tiled).toList();
    return (tiled.firstWhere((s) => s.isClaude), tiled.where((s) => !s.isClaude).firstOrNull);
  }

  testWidgets('a Claude agent\'s tile bar has the Terminal | Chat toggle (the terminal selected), a Codex tile has none; the context is the % alone', (tester) async {
    final (claude, other) = await open(tester);
    expect(find.byTooltip('Terminal'), findsWidgets);
    expect(find.byTooltip('Chat'), findsWidgets);
    final claudeTiles = find.byTooltip('Chat').evaluate().length;
    final tiled = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)].where(TilesScreen.tiled).toList();
    expect(claudeTiles, tiled.where((s) => s.isClaude && s.sessionName != null).length, reason: 'one toggle per Claude agent');
    if (other != null) expect(claudeTiles, lessThan(tiled.length), reason: 'no toggle on ${other.logicalId}');
    // The context is the % in the bar, with no line under it.
    final pct = claude.contextUsedPercent;
    if (pct != null) expect(find.text('${pct.round()}%'), findsWidgets);
    expect(find.byType(FractionallySizedBox).evaluate().where((e) => (e.widget as FractionallySizedBox).widthFactor != null && (e.widget as FractionallySizedBox).heightFactor == null && pct != null && ((e.widget as FractionallySizedBox).widthFactor! - pct / 100).abs() < .001), isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('each tile bar has an Enlarge button that enlarges that tile', (tester) async {
    await open(tester);
    final before = find.byType(TerminalView).evaluate().length;
    expect(find.byTooltip(RegExp('^Enlarge ')), findsNWidgets(before));
    await tester.tap(find.byTooltip(RegExp('^Enlarge ')).first);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byTooltip(RegExp('^Enlarge ')), findsNothing, reason: 'one enlarged tile, no grid bars');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a tile\'s body is one dark colour in both themes, its border the line colour (amber only when the agent asks you)', (tester) async {
    final store = await installFakes();
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    tileViewsFile = () async => null;
    tileViews.value = const {};
    debugOpenTerminal = (h, t) async => FakeTerminal('view');
    final rig = rigFromFixture('r-conveyor');
    final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final dark in [false, true]) {
      final k = dark ? Tokens.dark : Tokens.light;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(MaterialApp(home: phone(store, TilesScreen(rig: rig, seats: seats, projectName: 'app'), dark: dark, width: 1400, height: 900)));
      await tester.pump(const Duration(milliseconds: 300));
      final bodies = find.byWidgetPredicate((w) => w is DecoratedBox && w.position == DecorationPosition.background && [for (final st in Status.values) st.termBg(k)].contains((w.decoration as BoxDecoration).color));
      expect(bodies, findsNWidgets(find.byType(TerminalView).evaluate().length), reason: 'every tile body is the terminal ground, washed with its status ($dark)');
      final borders = find.byWidgetPredicate((w) => w is DecoratedBox && w.position == DecorationPosition.foreground && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).border is Border);
      for (final e in borders.evaluate()) {
        final c = ((e.widget as DecoratedBox).decoration as BoxDecoration).border!.top.color;
        expect(c, anyOf(k.border, k.waitLine, k.ink), reason: 'line colour, amber for needs-you, ink for focus');
      }
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('on a phone the tiles are one to a row, 200 high, and the page scrolls', (tester) async {
    final store = await installFakes();
    isDesktop = false;
    tileViewsFile = () async => null;
    tileViews.value = const {};
    debugOpenTerminal = (h, t) async => FakeTerminal('view');
    final rig = rigFromFixture('r-conveyor');
    final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
    await tester.binding.setSurfaceSize(const Size(390, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: phone(store, TilesScreen(rig: rig, seats: seats, projectName: 'app'), width: 390, height: 700)));
    await tester.pump(const Duration(milliseconds: 300));
    final rects = [for (final e in find.byType(ClipRect).evaluate().where((e) => find.descendant(of: find.byWidget(e.widget), matching: find.byType(TerminalView)).evaluate().isNotEmpty)) tester.getRect(find.byWidget(e.widget))];
    rects.removeWhere((r) => r.height > 300); // the scroll view's own clip
    expect(rects.length, greaterThanOrEqualTo(3));
    expect({for (final r in rects) r.left.round()}, hasLength(1), reason: 'one column');
    expect(rects.first.height, closeTo(194, 2), reason: '200 high less the 3 px margins');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('on a phone a drag on a small tile scrolls the page, not the terminal; an enlarged tile is the terminal\'s', (tester) async {
    final store = await installFakes();
    isDesktop = false;
    tileViewsFile = () async => null;
    tileViews.value = const {};
    debugOpenTerminal = (h, t) async => FakeTerminal('view');
    final rig = rigFromFixture('r-conveyor');
    final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
    await tester.binding.setSurfaceSize(const Size(390, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: phone(store, TilesScreen(rig: rig, seats: seats, projectName: 'app'), width: 390, height: 700)));
    await tester.pump(const Duration(milliseconds: 300));
    final list = find.descendant(of: find.byType(SingleChildScrollView), matching: find.byType(Scrollable)).first;
    expect(tester.state<ScrollableState>(list).position.pixels, 0);
    await tester.drag(find.byType(TerminalView).first, const Offset(0, -150));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.state<ScrollableState>(list).position.pixels, greaterThan(100), reason: 'the page scrolled under the finger');
    await tester.tap(find.byTooltip(RegExp('^Enlarge ')).at(1)); // the first is partly scrolled off
    await tester.pump(const Duration(seconds: 1));
    expect(tester.state<ScrollableState>(list).position.pixels, 0, reason: 'the enlarged tile starts at the top');
    final open = [
      for (var i = 0; i < find.byType(TerminalView).evaluate().length; i++)
        tester.widget<IgnorePointer>(find.ancestor(of: find.byType(TerminalView).at(i), matching: find.byType(IgnorePointer)).first).ignoring
    ];
    expect(open.where((ignoring) => !ignoring), hasLength(1), reason: 'only the enlarged terminal takes touches');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the Chat toggle shows the chat in that tile (the terminal stays connected under it), the choice sticks per agent, the small tile has no pickers', (tester) async {
    await open(tester);
    final terminals = find.byType(TerminalView).evaluate().length;
    await tester.tap(find.byTooltip('Chat').first);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(ChatPage), findsOneWidget, reason: 'the tile shows its chat');
    expect(tileViews.value.values, contains(AgentView.chat), reason: 'the choice is kept per agent');
    expect(find.byType(TerminalView, skipOffstage: false).evaluate().length, terminals, reason: 'every terminal is still there');
    final composer = find.descendant(of: find.byType(ChatPage), matching: find.byType(Composer));
    if (composer.evaluate().isNotEmpty) {
      expect(find.descendant(of: composer, matching: find.text('Default')), findsNothing, reason: 'a small tile is the reply box alone: no pickers');
    }
    // Back: the terminal, and the choice with it.
    await tester.tap(find.byTooltip('Terminal').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(ChatPage), findsNothing);
    expect(tileViews.value.values, isNot(contains(AgentView.chat)));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a double click on the bar enlarges a tile; on a chat body it does not (it selects a word there); the ⋯ has Enlarge and Info', (tester) async {
    final (claude, _) = await open(tester);
    await tester.tap(find.byTooltip('Chat').first);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final chat = find.byType(ChatPage);
    expect(chat, findsOneWidget);
    final body = tester.getCenter(chat);
    await tester.tapAt(body);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(body);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(TerminalView, skipOffstage: false).evaluate().length, greaterThan(1), reason: 'still the grid: a chat body is not a double-click target');
    // The bar: its name.
    final bar = tester.getTopLeft(find.text(claude.logicalId).first) + const Offset(2, 4);
    await tester.tapAt(bar);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(bar);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byTooltip('Shrink'), findsOneWidget, reason: 'enlarged: the header has the Shrink icon');
    await tester.tap(find.byTooltip('Shrink'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byTooltip('Shrink'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('an enlarged chat tile shrinks back with a double click on its agent row, not on its body', (tester) async {
    final (claude, _) = await open(tester);
    await tester.tap(find.byTooltip('Chat').first);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final bar = tester.getTopLeft(find.text(claude.logicalId).first) + const Offset(2, 4);
    await tester.tapAt(bar);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(bar);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byTooltip('Shrink'), findsOneWidget, reason: 'enlarged');
    final body = tester.getCenter(find.byType(ChatPage));
    await tester.tapAt(body);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(body);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byTooltip('Shrink'), findsOneWidget, reason: 'a double click in the chat body is a word selection: still enlarged');
    final row = tester.getTopLeft(find.descendant(of: find.byType(AgentHeader), matching: find.text(claude.logicalId))) + const Offset(2, 4);
    await tester.tapAt(row);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(row);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byTooltip('Shrink'), findsNothing, reason: 'a double click on the agent row shrinks it back');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a tile\'s ⋯ has Enlarge and Info first, then the agent\'s list', (tester) async {
    final (claude, _) = await open(tester);
    trackMenuAnchor();
    await tester.tap(find.byTooltip('Actions for ${claude.logicalId}').first);
    await tester.pumpAndSettle();
    expect(find.text('Enlarge'), findsOneWidget);
    expect(find.text('Info'), findsOneWidget);
    expect(find.text('Agent details'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a chat tile\'s hidden terminal never gets the keyboard: not after switching to Chat, not when the chat tile is enlarged', (tester) async {
    final typed = <String>[];
    final (claude, _) = await open(tester, typed: typed);
    // Baseline: a focused terminal tile gets the key.
    await tester.tapAt(tester.getCenter(find.byType(TerminalView).first));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(typed, isNotEmpty, reason: 'a focused terminal tile receives Enter (the probe is live)');
    // (a) Focus the terminal, then switch THAT tile to Chat: the key goes nowhere.
    await tester.tap(find.byTooltip('Chat').first);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    typed.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(typed, isEmpty, reason: 'switching to Chat leaves no key reaching the hidden terminal');
    // (b) Enlarge the chat tile (a post-frame refocus and the terminal's autofocus must not take it back).
    tilesEnlarge('r-conveyor', claude.logicalId);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(typed, isEmpty, reason: 'enlarging a chat tile leaves no key reaching the hidden terminal');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  for (final dark in [false, true]) {
    testWidgets('a chat tile\'s body is the page ground, not the terminal\'s dark background (${dark ? 'dark' : 'light'}): readable text', (tester) async {
      final store = await installFakes();
      isDesktop = true;
      addTearDown(() => isDesktop = false);
      tileViewsFile = () async => null;
      tileViews.value = const {};
      debugOpenTerminal = (h, t) async => FakeTerminal('view');
      final rig = rigFromFixture('r-conveyor');
      final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
      await tester.binding.setSurfaceSize(const Size(1400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final k = dark ? Tokens.dark : Tokens.light;
      await tester.pumpWidget(MaterialApp(home: phone(store, TilesScreen(rig: rig, seats: seats, projectName: 'app'), dark: dark)));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byTooltip('Chat').first);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final box = find.ancestor(of: find.byType(ChatPage), matching: find.byType(ColoredBox)).first;
      expect(tester.widget<ColoredBox>(box).color, k.ground, reason: 'the chat sits on the page ground, so the theme\'s ink reads on it');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });
  }

  for (final dark in [false, true]) {
    testWidgets('a needs-you chat tile\'s state border shows on all four edges (${dark ? 'dark' : 'light'}), not only where the chat does not cover it', (tester) async {
      final store = await installFakes();
      isDesktop = true;
      addTearDown(() => isDesktop = false);
      tileViewsFile = () async => null;
      tileViews.value = const {};
      debugOpenTerminal = (h, t) async => FakeTerminal('view');
      final rig = rigFromFixture('r-conveyor');
      final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
      await tester.binding.setSurfaceSize(const Size(1400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final k = dark ? Tokens.dark : Tokens.light;
      await tester.pumpWidget(RepaintBoundary(
          key: const ValueKey('shot'), child: MaterialApp(home: phone(store, TilesScreen(rig: rig, seats: seats, projectName: 'app'), dark: dark, width: 1400, height: 900))));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byTooltip('Chat').first); // lead: it needs you
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final border = find.ancestor(of: find.byType(ChatPage), matching: find.byWidgetPredicate((w) => w is DecoratedBox && w.position == DecorationPosition.foreground)).first;
      final r = tester.getRect(border);
      final image = (await tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('shot')));
        return boundary.toImage();
      }))!;
      final bytes = (await tester.runAsync(() => image.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
      int at(double x, double y) => (bytes.getUint32((y.toInt() * image.width + x.toInt()) * 4) >> 8) & 0xFFFFFF; // RGB
      final wait = k.waitLine.toARGB32() & 0xFFFFFF;
      final mid = r.center;
      expect(at(r.left + 0.5, mid.dy), wait, reason: 'left edge');
      expect(at(r.right - 1.5, mid.dy), wait, reason: 'right edge');
      expect(at(mid.dx, r.top + 0.5), wait, reason: 'top edge');
      expect(at(mid.dx, r.bottom - 1.5), wait, reason: 'bottom edge');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });
  }

  testWidgets('a file dropped on a chat tile reaches only the chat: its hidden terminal\'s drop target is off; a terminal tile still takes drops', (tester) async {
    await open(tester);
    bool holdsTerminal(Element e) {
      var found = false;
      void walk(Element c) {
        if (found) return;
        if (c.widget is TerminalView) {
          found = true;
          return;
        }
        c.visitChildren(walk);
      }

      walk(e);
      return found;
    }

    List<Element> terminalTargets() => find.byType(DropTarget, skipOffstage: false).evaluate().where(holdsTerminal).toList();
    bool enabled(Element e) => (e.widget as DropTarget).enable;
    final before = terminalTargets();
    expect(before, isNotEmpty);
    expect(before.every(enabled), isTrue, reason: 'every terminal tile takes drops');
    await tester.tap(find.byTooltip('Chat').first);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final after = terminalTargets();
    expect(after.where((e) => !enabled(e)), hasLength(1), reason: 'the chat tile\'s terminal does not take the drop');
    expect(after.where(enabled), hasLength(before.length - 1), reason: 'the others still do');
    final chatTargets = find.descendant(of: find.byType(ChatPage), matching: find.byType(DropTarget)).evaluate();
    expect(chatTargets, hasLength(1));
    expect(chatTargets.every(enabled), isTrue, reason: 'the chat takes it');
    await tester.tap(find.byTooltip('Terminal').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(terminalTargets().every(enabled), isTrue, reason: 'back on Terminal: every tile takes drops again');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}

class _Typing extends FakeTerminal {
  _Typing(this.typed) : super('view');
  final List<String> typed;
  @override
  void sendRaw(String data) => typed.add(data);
}
