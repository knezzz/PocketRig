import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:pocket_rig/ui/status_shape.dart' show Status;
import 'package:pocket_rig/ui/dashboard_screen.dart' show DashboardScreen;
import 'package:pocket_rig/ui/tiles_screen.dart' show TilesScreen;
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/data/host_store.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/kit.dart' show AgentRow, PageHeader;
import 'package:pocket_rig/ui/common.dart' show toast;
import 'package:pocket_rig/ui/main_agent.dart';
import 'package:pocket_rig/ui/theme.dart' show animateStatusSpinners;

import 'desktop_test.dart' show pumpDesktop;
import 'golden/fixtures.dart';

void main() {
  setUp(() => animateStatusSpinners = false);

  test('the main agent ref round trips and compares by computer, team and seat', () {
    const a = MainAgentRef('h1', 'conveyor', 'lead');
    expect(MainAgentRef.fromJson(a.toJson()), a);
    expect(a, isNot(const MainAgentRef('h1', 'conveyor', 'builder')));
    expect(a, isNot(const MainAgentRef('h2', 'conveyor', 'lead')));
  });

  test('the mark is kept across a restart, one at a time, and cleared', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final store = HostStore();
    await store.load();
    expect(store.mainAgent, isNull);
    await store.setMainAgent(const MainAgentRef('h', 'conveyor', 'lead'));
    await store.setMainAgent(const MainAgentRef('h', 'conveyor', 'impl'));
    final again = HostStore();
    await again.load();
    expect(again.mainAgent, const MainAgentRef('h', 'conveyor', 'impl'), reason: 'the second mark replaced the first and survived');
    await again.setMainAgent(null);
    final last = HostStore();
    await last.load();
    expect(last.mainAgent, isNull);
  });

  testWidgets('before its computer has listed its teams the entry holds its place (name, no state), so the list does not jump when it arrives', (tester) async {
    final store = await installFakes();
    await store.setMainAgent(MainAgentRef(homelab.id, 'conveyor', 'lead'));
    final v = mainView(store)!;
    expect(v.kind, MainKind.loading);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MainAgentCard(v))));
    expect(find.text('lead'), findsOneWidget);
    expect(tester.getSize(find.byType(MainAgentCard)).height, greaterThan(40));
  });

  testWidgets('the sidebar entry: choose, shown with its state, hidden while its team is stopped, greyed offline and when removed', (tester) async {
    final store = await installFakes();
    await pumpDesktop(tester, store);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final feed = fleet.feedFor(homelab);
    final rigs = feed.rigs;
    final conveyor = rigs.firstWhere((r) => r.rig.name == 'conveyor');
    expect(find.text('Choose a main agent'), findsOneWidget, reason: 'none marked');

    await store.setMainAgent(MainAgentRef(homelab.id, 'conveyor', conveyor.seats.first.logicalId));
    await tester.pump();
    final name = conveyor.seats.first.logicalId;
    expect(find.text('Choose a main agent'), findsNothing);
    final entry = find.bySemanticsLabel(RegExp('^Main agent $name, .*Opens its chat\$'));
    expect(entry, findsOneWidget);
    final view = mainView(store)!;
    expect(view.kind, MainKind.shown);
    expect(view.status, isNotNull);

    // Its team stops: the entry goes away, and comes back when it runs again.
    feed.rigs = [
      for (final r in rigs)
        if (r.rig.name == 'conveyor')
          RigWithSeats(
              Rig(id: r.rig.id, name: r.rig.name, nodeCount: r.rig.nodeCount, runningCount: 0, attentionCount: 0, status: 'stopped'), r.seats)
        else
          r
    ];
    feed.notifyListeners();
    await tester.pump();
    expect(mainView(store)!.kind, MainKind.hidden);
    expect(find.bySemanticsLabel(RegExp('^Main agent $name')), findsNothing);
    expect(find.text('Choose a main agent'), findsNothing, reason: 'hidden is not "none"');
    feed.rigs = rigs;
    feed.notifyListeners();
    await tester.pump();
    expect(entry, findsOneWidget);

    // Its computer can't be reached: greyed, says so.
    feed.error = 'no route';
    feed.notifyListeners();
    await tester.pump();
    expect(mainView(store)!.kind, MainKind.offline);
    expect(find.text('Offline'), findsOneWidget);
    feed.error = null;

    // Its team is gone from a settled list: greyed, says so, and the mark stays.
    await store.setMainAgent(MainAgentRef(homelab.id, 'gone-team', 'lead'));
    await tester.pump();
    expect(mainView(store)!.kind, MainKind.removed);
    expect(find.text('Removed'), findsOneWidget);
    expect(find.text('Team removed'), findsOneWidget);
    expect(store.mainAgent, isNotNull, reason: 'nothing clears it by itself');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('with the sidebar hidden the Mac shows the main agent as a chip in the top bar', (tester) async {
    final store = await installFakes();
    await store.setMainAgent(MainAgentRef(homelab.id, 'conveyor', 'lead'));
    await pumpDesktop(tester, store);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final chip = find.byType(MainAgentChipView);
    expect(find.byType(MainAgentCard), findsOneWidget, reason: 'the sidebar entry');
    expect(chip, findsNothing, reason: 'not while the sidebar shows it');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.backslash);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump(const Duration(seconds: 1));
    expect(chip, findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^Main agent lead, .*Opens its chat$')), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  for (final width in [390.0, 320.0]) {
    testWidgets('the phone chip at ${width.toInt()} px: ${width < 360 ? 'star and state, the title keeps its room' : 'with the name'}; its tap target is 44 tall', (tester) async {
      final store = await installFakes();
      await store.setMainAgent(MainAgentRef(homelab.id, 'conveyor', 'lead'));
      tester.view.physicalSize = Size(width, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      fleet.sync(store.hosts);
      await tester.pumpWidget(MaterialApp(home: phone(store, const Scaffold(body: PageHeader(title: 'Needs you 3')), width: width)));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.byType(MainAgentChipView), findsOneWidget);
      final chip = find.descendant(of: find.byType(MainAgentChipView), matching: find.text('lead'));
      expect(chip, width < 360 ? findsNothing : findsOneWidget);
      expect(find.text('Needs you 3'), findsOneWidget, reason: 'the title is whole');
      final box = tester.getSize(find.descendant(of: find.byType(MainAgentChipView), matching: find.byType(GestureDetector)).first);
      expect(box.height, greaterThanOrEqualTo(44));
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a toast with Undo is at most 480 wide in a wide window, Undo beside its text', (tester) async {
    final store = await installFakes();
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(home: phone(store, Scaffold(body: Builder(builder: (c) {
      ctx = c;
      return const SizedBox();
    })), width: 1200)));
    toast(ctx, 'lead is now the main agent', action: 'Undo', onAction: () {});
    await tester.pump(const Duration(milliseconds: 500));
    final box = tester.getRect(find.ancestor(of: find.text('Undo'), matching: find.byType(Material)).first);
    expect(box.width, lessThanOrEqualTo(480));
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets('a greyed entry says why when tapped', (tester) async {
    final store = await installFakes();
    await pumpDesktop(tester, store);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final feed = fleet.feedFor(homelab);
    await store.setMainAgent(MainAgentRef(homelab.id, 'gone-team', 'lead'));
    await tester.pump();
    await tester.tap(find.text('Removed'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('lead can\'t be opened: team removed'), findsOneWidget);
    await store.setMainAgent(MainAgentRef(homelab.id, 'conveyor', 'lead'));
    feed.error = 'no route';
    feed.notifyListeners();
    await tester.pump();
    await tester.tap(find.text('Offline'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('is offline. It opens again when the computer is back'), findsOneWidget);
    feed.error = null;
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a greyed entry has one action: Retry offline, Change when the agent is gone (it opens the choice)', (tester) async {
    final store = await installFakes();
    await pumpDesktop(tester, store);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final feed = fleet.feedFor(homelab);
    await store.setMainAgent(MainAgentRef(homelab.id, 'gone-team', 'lead'));
    await tester.pump();
    final card = find.byType(MainAgentCard);
    expect(find.descendant(of: card, matching: find.text('Retry')), findsNothing);
    await tester.tap(find.descendant(of: card, matching: find.text('Change')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Choose a main agent'), findsWidgets);
    expect(find.text('conveyor · homelab'), findsWidgets, reason: 'each agent says its team and computer');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 500));
    await store.setMainAgent(MainAgentRef(homelab.id, 'conveyor', 'lead'));
    feed.error = 'no route';
    feed.notifyListeners();
    await tester.pump();
    expect(find.descendant(of: card, matching: find.text('Change')), findsNothing);
    await tester.tap(find.descendant(of: card, matching: find.text('Retry')));
    await tester.pump(const Duration(milliseconds: 100));
    feed.error = null;
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('the star shows on the Dashboard row and in the Mac tile header of the marked agent', (tester) async {
    final store = await installFakes();
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    await store.setMainAgent(MainAgentRef(homelab.id, 'conveyor', 'impl'));
    await tester.binding.setSurfaceSize(const Size(1400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: phone(store, const DashboardScreen(), root: true, width: 1400, height: 1000)));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final rows = tester.widgetList<AgentRow>(find.byType(AgentRow)).toList();
    final i = rows.indexWhere((r) => r.name == 'impl' && r.place?.team == 'conveyor');
    expect(i, isNonNegative);
    expect(find.descendant(of: find.byType(AgentRow).at(i), matching: find.byType(MainStar)), findsOneWidget, reason: 'the Dashboard row');
    final row = find.byType(AgentRow).at(i);
    final nameRight = tester.getRect(find.descendant(of: row, matching: find.text('impl'))).right;
    final star = tester.getRect(find.descendant(of: row, matching: find.byType(MainStar)));
    expect(star.left - nameRight, lessThan(10), reason: 'the star is just after the name, not at the row\'s edge');
    expect(find.byType(MainStar), findsOneWidget, reason: 'only that one');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));

    final rig = rigFromFixture('r-conveyor');
    final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
    await tester.pumpWidget(MaterialApp(home: phone(store, TilesScreen(rig: rig, seats: seats, projectName: 'app'), width: 1400, height: 1000)));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(MainStar), findsOneWidget, reason: 'the tile header of impl, and no other');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the star sits beside the main agent in a list, and only there', (tester) async {
    final store = await installFakes();
    await store.setMainAgent(MainAgentRef(homelab.id, 'conveyor', 'lead'));
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    fleet.sync(store.hosts);
    final lead = seatFromFixture('r-conveyor', 'lead'), impl = seatFromFixture('r-conveyor', 'impl');
    await tester.pumpWidget(MaterialApp(
        home: phone(store, Scaffold(body: Column(children: [
          AgentRow(name: 'lead', status: Status.idle, mainMark: MainMarkOfSeat(lead)),
          AgentRow(name: 'impl', status: Status.idle, mainMark: MainMarkOfSeat(impl)),
        ])))));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.descendant(of: find.byType(AgentRow).at(0), matching: find.byType(MainStar)), findsOneWidget);
    expect(find.descendant(of: find.byType(AgentRow).at(1), matching: find.byType(MainStar)), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('the agent menu row marks, moves with Undo, and clears; an agent outside a team has none', (tester) async {
    final store = await installFakes();
    await pumpDesktop(tester, store);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final conveyor = fleet.feedFor(homelab).rigs.firstWhere((r) => r.rig.name == 'conveyor');
    final a = conveyor.seats[0], b = conveyor.seats[1];
    final ctx = tester.element(find.byType(Scaffold).first);
    ({IconData icon, String label, VoidCallback run})? row(Seat s) => mainAgentRow(ctx, 'conveyor', s);

    expect(row(a)!.label, 'Make main agent');
    row(a)!.run();
    await tester.pump();
    expect(store.mainAgent, MainAgentRef(homelab.id, 'conveyor', a.logicalId));
    expect(row(a)!.label, 'Clear main agent');
    expect(row(b)!.label, 'Make main agent', reason: 'another agent: it moves the mark');

    row(b)!.run();
    await tester.pump();
    expect(store.mainAgent!.logicalId, b.logicalId, reason: 'one main agent');
    expect(find.text('${b.logicalId} is now your main agent. ${a.logicalId} is no longer main.'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Undo'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(store.mainAgent!.logicalId, a.logicalId, reason: 'Undo puts the old one back');

    row(a)!.run();
    await tester.pump();
    expect(store.mainAgent, isNull, reason: 'cleared');
    expect(mainAgentRow(ctx, 'no team', a), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });
}
