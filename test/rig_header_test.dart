import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/rig/rig_room.dart' show RigRoomScreen, RemindersScreen;
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/ui/kit.dart' show KillBar, PageHeader;
import 'package:pocket_rig/ui/rig/overview_tab.dart' show RigBody;
import 'package:pocket_rig/ui/chat/rig_chat_pager.dart' show RigChatPager;
import 'package:pocket_rig/ui/chat_screen.dart' show ChatScreen;
import 'package:pocket_rig/ui/rig/rig_header.dart' show RigViewSwitch;
import 'package:pocket_rig/ui/rig/rig_host.dart' show RigHost, RigMode;
import 'package:pocket_rig/ui/rig_screen.dart';
import 'package:pocket_rig/ui/rig/rig_subline.dart' show RigSubLine;
import 'package:pocket_rig/ui/agent_header.dart' show AgentHeader;
import 'package:pocket_rig/ui/tiles_screen.dart' show TilesScreen, tilesEnlarge;
import 'package:pocket_rig/ui/app_icon.dart';
import 'package:pocket_rig/ui/host_color.dart' show contrastRatio;
import 'package:pocket_rig/ui/status_shape.dart';
import 'package:pocket_rig/ui/theme.dart' show Tokens;
import 'package:pocket_rig/ui/theme.dart' show animateStatusSpinners;

import 'golden/fixtures.dart';

Future<void> _open(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final store = await installFakes();
  await tester.pumpWidget(MaterialApp(
      home: phone(store, RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', initialTab: 0), width: size.width)));
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  // The Agents tab's Danger zone, scrolled to the foot of the tab.
  Future<void> toDangerZone(WidgetTester tester) async {
    final list = tester.state<ScrollableState>(find.descendant(of: find.byType(RigBody), matching: find.byType(Scrollable)).first).position;
    for (var i = 0; i < 3; i++) {
      list.jumpTo(list.maxScrollExtent);
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 300));
  }

  setUp(() => animateStatusSpinners = false);

  testWidgets('phone: no Mac buttons and no tiles; the ⋯ sheet has New, Message all, Room, Reminders and Rig details above the rig\'s options; Room and Reminders open their screens',
      (tester) async {
    await _open(tester, const Size(390, 900));
    expect(find.widgetWithText(FilledButton, 'New'), findsNothing, reason: 'no Mac buttons on a phone');
    expect(find.bySemanticsLabel('Room'), findsNothing, reason: 'no tiles under the header either');
    await tester.tap(find.byTooltip('Team options'));
    await tester.pumpAndSettle();
    final y = {for (final t in ['New', 'Message all', 'Room', 'Reminders', 'Rename…']) t: tester.getTopLeft(find.text(t).last).dy};
    expect(y['New']! < y['Message all']! && y['Message all']! < y['Room']! && y['Room']! < y['Reminders']! && y['Reminders']! < y['Rename…']!, isTrue,
        reason: 'the rig actions first, then the rig\'s options');
    expect(find.text('Team details'), findsNothing, reason: 'this is the rig page');
    await tester.tap(find.text('Room').last);
    await tester.pumpAndSettle();
    expect(find.byType(RigRoomScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Team options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reminders').last);
    await tester.pumpAndSettle();
    expect(find.byType(RemindersScreen), findsOneWidget);
    await _close(tester);
  });

  testWidgets('the phone rig page header: the rig icon in its worst state\'s colour', (tester) async {
    await _open(tester, const Size(390, 900));
    final icon = find.byWidgetPredicate((w) => w is AppIcon && w.kind == AppIconKind.rig);
    expect(icon, findsOneWidget, reason: 'the rig icon leads the title');
    expect(tester.widget<AppIcon>(icon).color, Tokens.light.waitDot, reason: 'conveyor has seats that need you: the worst state\'s colour');
    expect(find.descendant(of: find.byType(PageHeader), matching: find.byType(StatusIcon)), findsNothing, reason: 'no state ring on it');
    await _close(tester);
  });

  testWidgets('a wide page has the actions as header buttons, not tiles', (tester) async {
    await _open(tester, const Size(1280, 800));
    expect(find.widgetWithText(FilledButton, 'New'), findsOneWidget);
    expect(find.descendant(of: find.byType(RigViewSwitch), matching: find.text('Details')), findsOneWidget, reason: 'the team\'s own bar has Details | Tiles');
    expect(find.widgetWithText(OutlinedButton, 'Team details'), findsNothing, reason: 'the switch takes its place');
    for (final a in ['Message all', 'Room', 'Reminders']) {
      expect(find.widgetWithText(OutlinedButton, a), findsNothing, reason: '$a is in the ⋯ menu, not on the bar');
    }
    await tester.tap(find.byTooltip('Team options'));
    await tester.pumpAndSettle();
    final menu = [for (final t in ['Message all', 'Room', 'Reminders', 'Rename…']) tester.getTopLeft(find.text(t).last).dy];
    expect([...menu]..sort(), menu, reason: 'Message all, Room, Reminders first, then the rig\'s options');
    await tester.tap(find.text('Reminders').last);
    await tester.pumpAndSettle();
    expect(find.byType(RemindersScreen), findsOneWidget, reason: 'the menu row has the bar button\'s callback');
    Navigator.of(tester.element(find.byType(RemindersScreen))).pop();
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'New'), findsOneWidget, reason: 'New is the filled one');
    final title = tester.getTopLeft(find.descendant(of: find.byType(PageHeader), matching: find.textContaining('conveyor')).first).dy;
    expect(tester.getTopLeft(find.widgetWithText(FilledButton, 'New')).dy, lessThan(title + 40), reason: 'in the bar, level with the title');
    // The line under the title runs across the page: it is its own row, not squeezed beside the buttons.
    expect(tester.getTopLeft(find.text('feat/409-retry')).dy, greaterThan(title + 20), reason: 'a row under the title');
    // The Danger zone is in the page column, like the header and the content.
    await toDangerZone(tester);
    const column = (1280 - 880) / 2;
    expect(tester.getTopLeft(find.text('Stop team…')).dx, greaterThanOrEqualTo(column), reason: 'Stop rig… inside the 880 column');
    await _close(tester);
  });

  testWidgets('on the Mac the team page has Details | Tiles (Details selected) before New, and no Team details button', (tester) async {
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    final handle = tester.ensureSemantics();
    await _open(tester, const Size(1280, 800));
    final sw = find.byType(RigViewSwitch);
    expect(sw, findsOneWidget);
    expect(tester.getSize(sw).height, 28);
    expect(tester.getTopLeft(sw).dx, lessThan(tester.getTopLeft(find.widgetWithText(FilledButton, 'New')).dx), reason: 'before New');
    expect(find.widgetWithText(OutlinedButton, 'Team details'), findsNothing);
    expect(tester.getSemantics(find.descendant(of: sw, matching: find.bySemanticsLabel('Details'))).flagsCollection.isSelected, Tristate.isTrue);
    expect(tester.getSemantics(find.descendant(of: sw, matching: find.bySemanticsLabel('Tiles'))).flagsCollection.isSelected, Tristate.isFalse);
    handle.dispose();
    await _close(tester);
  });

  testWidgets('a stopped team on the Mac: Tiles is there but disabled, and says why', (tester) async {
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    final handle = tester.ensureSemantics();
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = await installFakes();
    await tester.pumpWidget(MaterialApp(home: phone(store, RigScreen(rig: rigFromFixture('r-research'), projectName: 'app'), width: 1280)));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final tiles = find.bySemanticsLabel('Tiles, unavailable: ${RigViewSwitch.stoppedWhy}');
    expect(tiles, findsOneWidget);
    expect(tester.getSemantics(tiles).flagsCollection.isEnabled, Tristate.isFalse);
    expect(find.byTooltip(RigViewSwitch.stoppedWhy), findsOneWidget);
    // Disabled reads as disabled: half the muted label (faint equals muted in both themes).
    final label = tester.widget<Text>(find.descendant(of: find.byType(RigViewSwitch), matching: find.text('Tiles')));
    expect(label.style?.color?.a, closeTo(0.5, 0.01));
    await tester.tap(find.descendant(of: find.byType(RigViewSwitch), matching: find.text('Tiles')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(TilesScreen), findsNothing);
    expect(find.byType(RigScreen), findsOneWidget);
    handle.dispose();
    await _close(tester);
  });

  testWidgets('the same row on the page, the tiles and the chat; Details | Tiles switches page and tiles, and the chat\'s Team details opens the page (one route throughout)',
      (tester) async {
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = await installFakes();
    final depth = _Depth();
    await tester.pumpWidget(MaterialApp(
        navigatorObservers: [depth],
        home: phone(store, RigHost(rig: rigFromFixture('r-conveyor'), projectName: 'app', initial: RigMode.rig), width: 1280)));
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    final before = depth.routes;
    Finder on(Type t) => find.byType(t);
    Future<void> go(Type from, String label, Type to) async {
      expect(on(from), findsOneWidget);
      await tester.tap(find.descendant(of: on(from), matching: find.text(label)));
      await settle();
      expect(on(to), findsOneWidget, reason: label);
      expect(on(from), findsNothing, reason: 'replaced, not stacked');
    }

    // The same row on every view, the ⋯ at the same right edge, Message all, Room and Reminders in the ⋯ menu: on the team's own
    // views (page, tiles) Details | Tiles and New; over an agent's chat New and Team details.
    Rect control(String label) {
      final f = find.widgetWithText(OutlinedButton, label).evaluate().isNotEmpty
          ? find.widgetWithText(OutlinedButton, label)
          : find.widgetWithText(FilledButton, label);
      expect(f, findsOneWidget, reason: label);
      return tester.getRect(f);
    }

    double edge() => tester.getRect(find.byTooltip('Team options')).right;
    void teamBar(String selected) {
      final sw = find.byType(RigViewSwitch);
      expect(sw, findsOneWidget);
      expect(tester.widget<RigViewSwitch>(sw).view, selected == 'Details' ? RigMode.rig : RigMode.tiles);
      expect(tester.getRect(sw).left, lessThan(control('New').left), reason: 'the switch, then New');
      expect(find.widgetWithText(OutlinedButton, 'Team details'), findsNothing);
      for (final gone in ['Message all', 'Room', 'Reminders']) {
        expect(find.widgetWithText(OutlinedButton, gone), findsNothing, reason: '$gone is in the ⋯ menu');
      }
      expect(find.byTooltip('Team options'), findsOneWidget);
    }

    void bar() {
      control('New');
      control('Team details');
      expect(find.byType(RigViewSwitch), findsNothing, reason: 'over a chat neither view is on show: Team details stays');
      for (final gone in ['Message all', 'Room', 'Reminders']) {
        expect(find.widgetWithText(OutlinedButton, gone), findsNothing, reason: '$gone is in the ⋯ menu');
      }
      expect(find.byTooltip('Team options'), findsOneWidget);
    }

    String name() {
      final head = find.byType(PageHeader).first;
      return (tester.widget(find.descendant(of: head, matching: find.textContaining('conveyor')).first) as Text).data ?? '';
    }

    teamBar('Details');
    final nameOnPage = name(), edgeOnPage = edge();
    expect(find.byType(RigSubLine), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(RigViewSwitch), matching: find.text('Tiles')));
    await settle();
    expect(find.byType(TilesScreen), findsOneWidget);
    teamBar('Tiles');
    expect(name(), nameOnPage, reason: 'the same title text');
    expect(edge(), edgeOnPage, reason: 'the ⋯ at the same right edge');
    // An enlarged tile: the same rig bar, and the agent's row right under it.
    tilesEnlarge('r-conveyor', 'lead');
    await settle();
    expect(find.byType(AgentHeader), findsOneWidget);
    teamBar('Tiles');
    expect(tester.getTopLeft(find.byType(AgentHeader)).dy, tester.getBottomLeft(find.byType(PageHeader).first).dy, reason: 'the agent row sits against the bar');
    await tester.tap(find.descendant(of: find.byType(RigViewSwitch), matching: find.text('Details')));
    await settle();
    expect(find.byType(RigScreen), findsOneWidget);
    // The rig's chat (an agent opened from it takes its place here).
    final lead = seatFromFixture('r-conveyor', 'lead');
    Navigator.of(tester.element(find.byType(RigScreen))).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => ChatScreen(rigName: 'conveyor', seat: lead, asChat: true)));
    await settle();
    bar();
    expect(name(), nameOnPage, reason: 'the chat has the same title text');
    expect(edge(), edgeOnPage, reason: 'the chat\'s ⋯ at the same right edge');
    await go(RigChatPager, 'Team details', RigScreen); // from the chat: the rig's page, in a host
    expect(depth.routes, before, reason: 'the switches added no route: one Back leaves the rig');
    await _close(tester);
  });

  testWidgets('no Tiles button on a phone', (tester) async {
    await _open(tester, const Size(390, 900));
    expect(find.text('Tiles'), findsNothing);
    await _close(tester);
  });

  testWidgets('on a wide page the Agents tab has Work and Activity in a right column; on a phone they are under the agents',
      (tester) async {
    await _open(tester, const Size(1280, 900));
    final agents = tester.getTopLeft(find.text('Agents · 4'));
    final work = tester.getTopLeft(find.text('Work · 4 open'));
    expect(work.dx, greaterThan(agents.dx + 400), reason: 'beside the agents');
    expect(work.dy, lessThan(agents.dy + 60), reason: 'level with them');
    await _close(tester);

    await _open(tester, const Size(390, 1800));
    expect(tester.getTopLeft(find.text('Work · 4 open')).dy, greaterThan(tester.getTopLeft(find.text('Agents · 4')).dy + 100), reason: 'under them');
    await _close(tester);
  });

  testWidgets('the Danger zone\'s Stop is outlined (red text and hairline) and its red passes 4.5:1 on the light and the dark ground',
      (tester) async {
    for (final dark in [false, true]) {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = await installFakes();
      await tester.pumpWidget(MaterialApp(
          home: phone(store, RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app'), dark: dark)));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await toDangerZone(tester);
      final stop = find.widgetWithText(OutlinedButton, 'Stop team…');
      expect(stop, findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Stop team…'), findsNothing, reason: 'the filled red is for the confirm dialog');
      final red = tester.widget<OutlinedButton>(stop).style!.foregroundColor!.resolve({})!;
      final ground = (dark ? Tokens.dark : Tokens.light).ground;
      expect(contrastRatio(red, ground), greaterThanOrEqualTo(4.5), reason: dark ? 'dark' : 'light');
      await _close(tester);
    }
  });

  testWidgets('the Agents tab scrolls to its last line: the Danger zone ends on screen, on a wide page and on a phone', (tester) async {
    for (final size in [const Size(1280, 700), const Size(390, 700)]) {
      await _open(tester, size);
      await toDangerZone(tester);
      final stop = tester.getRect(find.widgetWithText(OutlinedButton, 'Stop team…'));
      expect(stop.bottom, lessThanOrEqualTo(size.height), reason: 'Stop rig… is reachable at ${size.width}');
      expect(find.byType(KillBar), findsNothing, reason: 'no pinned bar on a running rig');
      await _close(tester);
    }
  });
}

/// The number of routes on the navigator: a push adds one, a replace none.
class _Depth extends NavigatorObserver {
  int routes = 0;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => routes++;
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => routes--;
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => routes--;
}
