import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/rig/rig_room.dart' show RigRoomScreen, RemindersScreen;
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/ui/kit.dart' show PageHeader;
import 'package:pocket_rig/ui/chat/rig_chat_pager.dart' show RigChatPager;
import 'package:pocket_rig/ui/chat_screen.dart' show ChatScreen;
import 'package:pocket_rig/ui/rig_screen.dart' show RigScreen;
import 'package:pocket_rig/ui/open_teams_in.dart' show TeamView, openTeamsIn;
import 'package:pocket_rig/ui/rig/rig_tab_strip.dart' show RigTab;
import 'package:pocket_rig/ui/agent_header.dart' show AgentHeader;
import 'package:pocket_rig/ui/tiles_screen.dart' show TilesScreen, tilesEnlarge;
import 'package:pocket_rig/ui/host_color.dart' show contrastRatio;
import 'package:pocket_rig/ui/status_shape.dart';
import 'package:pocket_rig/ui/tab_strip.dart' show TabStrip;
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
  setUp(() => animateStatusSpinners = false);

  Finder tabs() => find.byWidgetPredicate((w) => w.runtimeType.toString().startsWith('TabStrip<'));
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('the team header: its name in its state\'s colour with the state icon, one line under it (the phone: project and computer), and one ⋯', (tester) async {
    await _open(tester, const Size(390, 900));
    final title = find.descendant(of: find.byType(PageHeader), matching: find.text('conveyor'));
    expect(title, findsOneWidget);
    expect(tester.widget<Text>(title).style?.color, Status.needsYou.color(Tokens.light), reason: 'conveyor has seats that need you');
    expect(find.descendant(of: find.byType(PageHeader), matching: find.byType(StatusShape)), findsOneWidget, reason: 'the state icon after the name');
    expect(find.text('app · homelab'), findsOneWidget, reason: 'the phone line: project and computer');
    expect(find.widgetWithText(FilledButton, 'New'), findsNothing, reason: 'no buttons in the header: New is in the ⋯ list');
    expect(find.byTooltip('Team options'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('a window\'s line also counts the agents and who needs you', (tester) async {
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    await _open(tester, const Size(1280, 800));
    expect(find.textContaining(RegExp(r'^app · homelab · 4 agents · \d+ need')), findsOneWidget);
    await _close(tester);
  });

  testWidgets('the ⋯ list has New, Message all, Room, Reminders, then the team\'s options; Room and Reminders open their screens',
      (tester) async {
    await _open(tester, const Size(390, 900));
    await tester.tap(find.byTooltip('Team options'));
    await tester.pumpAndSettle();
    final y = {for (final t in ['New', 'Message all', 'Room', 'Reminders', 'Rename…']) t: tester.getTopLeft(find.text(t).last).dy};
    expect(y['New']! < y['Message all']! && y['Message all']! < y['Room']! && y['Room']! < y['Reminders']! && y['Reminders']! < y['Rename…']!, isTrue,
        reason: 'the team actions first, then the team\'s options');
    expect(find.text('Team details'), findsNothing, reason: 'this is the team\'s screen');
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

  testWidgets('a stopped team has no Graph and no Tiles tab', (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = await installFakes();
    await tester.pumpWidget(MaterialApp(home: phone(store, RigScreen(rig: rigFromFixture('r-research'), projectName: 'app'))));
    await settle(tester);
    for (final t in ['Agents', 'Output', 'Work', 'Details']) {
      expect(find.descendant(of: tabs(), matching: find.text(t)), findsOneWidget, reason: t);
    }
    for (final t in ['Graph', 'Tiles']) {
      expect(find.descendant(of: tabs(), matching: find.text(t)), findsNothing, reason: t);
    }
    await _close(tester);
  });

  testWidgets('the Tiles are a tab: the header and tab row stay, the tiles are built when first opened and kept; the chat\'s Team details comes back to the one screen',
      (tester) async {
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = await installFakes();
    final depth = _Depth();
    await tester.pumpWidget(MaterialApp(
        navigatorObservers: [depth], home: phone(store, RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app'), width: 1280)));
    await settle(tester);
    final before = depth.routes;
    expect(find.byType(TilesScreen, skipOffstage: false), findsNothing, reason: 'not built until its tab opens');
    double edge() => tester.getRect(find.byTooltip('Team options')).right;
    final edgeOnAgents = edge();
    await tester.tap(find.descendant(of: tabs(), matching: find.text('Tiles')));
    await settle(tester);
    expect(find.byType(TilesScreen), findsOneWidget);
    expect(edge(), edgeOnAgents, reason: 'the ⋯ at the same right edge');
    // An enlarged tile: the agent row sits right under the tab row.
    tilesEnlarge('r-conveyor', 'lead');
    await settle(tester);
    expect(find.byType(AgentHeader), findsOneWidget);
    expect(tester.getTopLeft(find.byType(AgentHeader)).dy, closeTo(tester.getBottomLeft(find.byType(TabStrip<String>)).dy, 1.5), reason: 'the agent row sits against the tab row');
    await tester.tap(find.descendant(of: tabs(), matching: find.textContaining('Agents')));
    await settle(tester);
    expect(find.byType(TilesScreen, skipOffstage: false), findsOneWidget, reason: 'kept behind the other tab');
    // The team's chat (an agent opened from it takes its place here).
    final lead = seatFromFixture('r-conveyor', 'lead');
    Navigator.of(tester.element(find.byType(RigScreen))).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => ChatScreen(rigName: 'conveyor', seat: lead, asChat: true)));
    await settle(tester);
    expect(find.widgetWithText(OutlinedButton, 'Team details'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(RigChatPager), matching: find.text('Team details')));
    await settle(tester);
    expect(find.byType(RigScreen), findsOneWidget);
    expect(depth.routes, before, reason: 'the switches added no route: one Back leaves the team');
    await _close(tester);
  });

  testWidgets('with Open teams in: Tiles, the chat\'s Team details still opens the team\'s details, not its tiles', (tester) async {
    isDesktop = true;
    openTeamsIn.value = TeamView.details;
    addTearDown(() {
      isDesktop = false;
      openTeamsIn.value = TeamView.details;
    });
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = await installFakes();
    await tester.pumpWidget(MaterialApp(home: phone(store, RigScreen(key: UniqueKey(), rig: rigFromFixture('r-conveyor'), projectName: 'app'), width: 1280)));
    await settle(tester);
    final lead = seatFromFixture('r-conveyor', 'lead');
    Navigator.of(tester.element(find.byType(RigScreen))).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => ChatScreen(rigName: 'conveyor', seat: lead, asChat: true)));
    await settle(tester);
    openTeamsIn.value = TeamView.tiles;
    await tester.tap(find.descendant(of: find.byType(RigChatPager), matching: find.text('Team details')));
    await settle(tester);
    expect(find.byType(RigScreen), findsOneWidget);
    expect(find.byType(TilesScreen, skipOffstage: false), findsNothing, reason: 'Team details is the details, whatever teams open on');
    await _close(tester);
  });

  testWidgets('Details: Stop is outlined (red text) and its red passes 4.5:1 on the light and the dark ground; Delete once stopped', (tester) async {
    for (final dark in [false, true]) {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = await installFakes();
      await tester.pumpWidget(MaterialApp(
          home: phone(store, RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app', open: RigTab.details), dark: dark)));
      await settle(tester);
      await tester.scrollUntilVisible(find.text('Stop team'), 100, scrollable: find.byType(Scrollable).last);
      final stop = find.widgetWithText(OutlinedButton, 'Stop…');
      expect(stop, findsOneWidget);
      final red = tester.widget<OutlinedButton>(stop).style!.foregroundColor!.resolve({})!;
      final ground = (dark ? Tokens.dark : Tokens.light).ground;
      expect(contrastRatio(red, ground), greaterThanOrEqualTo(4.5), reason: dark ? 'dark' : 'light');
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
