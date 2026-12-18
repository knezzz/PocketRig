import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/chat_cache.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/data/projects.dart' show groupByWorktree;
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/agent_header.dart' show AgentHeader;
import 'package:pocket_rig/ui/desktop_shell.dart' show panelShows;
import 'package:pocket_rig/ui/chat_screen.dart' show ChatScreen;
import 'package:pocket_rig/ui/terminal_screen.dart' show TerminalScreen;
import 'package:pocket_rig/ui/rig/rig_header.dart' show RigDetailsButton;
import 'package:pocket_rig/ui/rig/rig_host.dart' show RigHost, RigMode;
import 'package:pocket_rig/ui/rig_screen.dart' show RigScreen;
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/terminal/transport.dart';
import 'package:pocket_rig/ui/agent_panels.dart'
    show AgentPanelDock, AgentInfoButton, DockTab, PanelPreviewHost, agentDockTab, agentPanelsFile;
import 'package:pocket_rig/ui/agent_panels_sheet.dart' show PanelsStrip;
import 'package:pocket_rig/ui/chat/session_pills.dart' show SessionPills;
import 'package:pocket_rig/ui/chat/seat_switcher.dart' show SeatSwitcher;
import 'package:pocket_rig/ui/desktop_menu.dart' show trackMenuAnchor;
import 'package:pocket_rig/ui/status_shape.dart';
import 'package:pocket_rig/ui/theme.dart' show Tokens, animateStatusSpinners, kText;
import 'package:pocket_rig/ui/tiles_screen.dart';
import 'package:xterm/xterm.dart';

import 'golden/fixtures.dart';

void main() {
  setUp(() => animateStatusSpinners = false);

  testWidgets('a rig with a seat in the main checkout and one with no folder opens its tiles with every seat at once (not after a poll)', (tester) async {
    final store = await installFakes();
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    debugOpenTerminal = (h, t) async => _Recording(<String>[]);
    final rig = rigFromFixture('r-conveyor');
    const repo = '/w/app';
    final cwds = {'lead': '$repo/.claude/worktrees/x', 'impl': '$repo/.claude/worktrees/x/lib', 'review': repo, 'tests': null};
    final seats = [
      for (final n in nodes['r-conveyor']!.take(4)) Seat.fromJson({...n, 'cwd': cwds[n['logicalId']], 'sessionStatus': 'running'})
    ];
    // The rig as the sidebar and the Rigs home hand it to the tiles: through the grouping, which used to cut it per place.
    final groups = groupByWorktree(Project(path: repo, rigs: [RigWithSeats(rig, seats)]));
    expect(groups, hasLength(1), reason: 'one place');
    final given = groups.single.rigs.single;
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: phone(store, TilesScreen(rig: given.rig, seats: given.seats, projectName: 'app'))));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(TerminalView), findsNWidgets(4), reason: 'all four agents on first open, before the agents poll');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a tile scrolled back into tmux\'s history shows Back to live, and it returns to the live output (as the single terminal does)', (tester) async {
    final store = await installFakes();
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    debugOpenTerminal = (h, t) async => FakeTerminal('view');
    final ran = <String>[];
    SshExec.debugConnect = (h) async => SshExec.fake((cmd) async {
          ran.add(cmd);
          return cmd.contains('pane_in_mode') ? '1' : '';
        });
    addTearDown(() => SshExec.debugConnect = null);
    final rig = rigFromFixture('r-conveyor');
    final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: phone(store, TilesScreen(rig: rig, seats: seats, projectName: 'app'))));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Back to live'), findsNothing);
    await tester.dragFrom(tester.getCenter(find.byType(TerminalView).first), const Offset(0, 200));
    await tester.pump(const Duration(milliseconds: 300));
    expect(ran.where((c) => c.contains('scroll-up')), isNotEmpty, reason: 'a drag down shows older lines');
    expect(find.text('Back to live'), findsOneWidget, reason: 'only the scrolled tile has it');
    ran.clear();
    await tester.tap(find.text('Back to live'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(ran.where((c) => c.contains('cancel')), isNotEmpty, reason: 'leaves copy mode');
    expect(find.text('Back to live'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Details | Tiles switches the rig page and the tiles in one screen: the tiles stay alive while the page shows, no reconnect, one client per seat; an agent opened from the page enlarges its tile',
      (tester) async {
    final store = await installFakes();
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    var opened = 0;
    debugOpenTerminal = (h, t) async {
      opened++;
      return FakeTerminal('view');
    };
    final rig = rigFromFixture('r-conveyor');
    final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
    final n = seats.where((s) => s.isAgent && s.state != SeatState.stopped).length;
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final routes = _Depth();
    await tester.pumpWidget(MaterialApp(
        navigatorObservers: [routes],
        home: phone(store, RigHost(rig: rig, seats: seats, projectName: 'app'), width: 1400, height: 900)));
    await tester.pump(const Duration(milliseconds: 200));
    final before = routes.count;
    expect(find.byType(TerminalView), findsNWidgets(n));
    expect(opened, n);
    final tilesState = tester.state(find.byType(TilesScreen));
    final details = find.byWidgetPredicate((w) => w is RigDetailsButton && w.label == 'Details');
    RigMode shown() => tester.widget<RigDetailsButton>(details).selected ? RigMode.rig : RigMode.tiles;
    expect(shown(), RigMode.tiles, reason: 'on the tiles Details is not selected');
    await tester.tap(details);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(RigScreen), findsOneWidget, reason: 'Details shows the page');
    expect(shown(), RigMode.rig, reason: 'while the page shows Details is selected');
    expect(find.byType(TilesScreen), findsNothing, reason: 'the tiles are hidden');
    expect(find.byType(TilesScreen, skipOffstage: false), findsOneWidget, reason: 'but still mounted');
    expect(opened, n, reason: 'no new connection while the page shows');

    await tester.tap(details); // selected: it goes back to the tiles
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(TilesScreen), findsOneWidget);
    expect(find.byType(RigScreen), findsNothing);
    expect(tester.state(find.byType(TilesScreen)), same(tilesState), reason: 'the same tiles, not rebuilt');
    expect(find.byType(TerminalView), findsNWidgets(n));
    expect(opened, n, reason: 'back on the tiles: no reconnect, one client per agent');
    expect(routes.count, before, reason: 'two screens, one route: Back leaves the team from either');

    // An agent opened from the page: the tile's client is the only one (it enlarges).
    await tester.tap(details);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tilesEnlarge('r-conveyor', 'lead'), isTrue, reason: 'the computer takes it even while the page shows');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(TilesScreen), findsOneWidget, reason: 'the tiles come up');
    expect(find.byType(RigScreen), findsNothing);
    expect(opened, n, reason: 'enlarging used the tile\'s own client');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('an enlarged tile gets the agent row under the rig row (name left; Switch to chat, panels toggle, ⋯ right), not a second page header; a rig chat\'s Terminal enlarges the live tile instead of opening a second client',
      (tester) async {
    final store = await installFakes();
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    var opened = 0;
    debugOpenTerminal = (h, t) async {
      opened++;
      return FakeTerminal('view');
    };
    final rig = rigFromFixture('r-conveyor');
    final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
    final n = seats.where((s) => s.isAgent && s.state != SeatState.stopped).length;
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: phone(store, RigHost(rig: rig, seats: seats, projectName: 'app'), width: 1400, height: 900)));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(AgentHeader), findsNothing, reason: 'no agent row while the grid shows');
    final lead = seatFromFixture('r-conveyor', 'lead');
    tester.state<NavigatorState>(find.byType(Navigator).last).push(
        MaterialPageRoute<void>(builder: (_) => ChatScreen(rigName: 'conveyor', seat: lead, asChat: true)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(ChatScreen), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(AgentHeader), matching: find.text('Switch to terminal')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(ChatScreen), findsNothing, reason: 'the chat went; the tile is the terminal');
    expect(find.byType(TerminalScreen), findsNothing, reason: 'no second terminal screen');
    expect(opened, n, reason: 'no second client for that agent');

    final row = find.byType(AgentHeader);
    expect(row, findsOneWidget, reason: 'the enlarged tile\'s agent row');
    expect(find.descendant(of: row, matching: find.text('lead')), findsOneWidget);
    expect(find.descendant(of: row, matching: find.byTooltip('Back')), findsNothing, reason: 'the team row above has the Back');
    // The rig row keeps Details | Tiles, New and the ⋯; Message all, Room and Reminders are on the rig's page.
    expect(find.text('New'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is RigDetailsButton && w.label == 'Details'), findsOneWidget);
    expect(find.text('Team details'), findsNothing, reason: 'Details takes its place on the team\'s own bar');
    for (final gone in ['Message all', 'Room', 'Reminders']) {
      expect(find.text(gone), findsNothing, reason: gone);
    }
    final rig0 = tester.getRect(find.byTooltip('Team options'));
    final agentMenu = tester.getRect(find.byTooltip('Actions for lead'));
    expect(agentMenu.right, lessThanOrEqualTo(rig0.right), reason: 'the agent ⋯ at the right edge, with the team ⋯ above');
    expect(tester.getRect(find.descendant(of: row, matching: find.text('lead'))).left, lessThan(300), reason: 'the name at the left');
    expect(tester.getRect(find.text('Switch to chat')).left, greaterThan(tester.getRect(find.descendant(of: row, matching: find.text('lead'))).right),
        reason: 'the switch, toggle and ⋯ on the right');
    // Around an enlarged chat the ground is the page's, not the terminals' dark one.
    Color? gutter() => tester.widget<Scaffold>(find.descendant(of: find.byType(TilesScreen), matching: find.byType(Scaffold)).first).backgroundColor;
    final k = Tokens.of(tester.element(row));
    expect(gutter(), k.termBg);
    await tester.tap(find.text('Switch to chat'));
    await tester.pump(const Duration(seconds: 1));
    expect(gutter(), k.ground);
    await tester.tap(find.text('Switch to terminal')); // the choice is remembered across tests
    await tester.pump(const Duration(seconds: 1));
    expect(gutter(), k.termBg);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('tiles > the enlarged tile\'s Chat > the chat\'s Rig details goes back to the one host on its page: one host, one client per seat, and the hidden tiles leave the sidebar alone',
      (tester) async {
    final store = await installFakes();
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    var opened = 0;
    debugOpenTerminal = (h, t) async {
      opened++;
      return FakeTerminal('view');
    };
    final rig = rigFromFixture('r-conveyor');
    final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
    final n = seats.where((s) => s.isAgent && s.state != SeatState.stopped).length;
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: phone(store, RigHost(rig: rig, seats: seats, projectName: 'app'), width: 1400, height: 900)));
    await tester.pump(const Duration(milliseconds: 200));
    expect(opened, n);
    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }

    tilesEnlarge('r-conveyor', 'lead');
    await settle();
    // ⋯ > Open as chat: the agent's own chat screen, over the tiles.
    await tester.tap(find.byTooltip('Actions for lead'));
    await settle();
    await tester.tap(find.text('Open as chat'));
    await settle();
    expect(find.byType(ChatScreen), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(ChatScreen), matching: find.text('Team details')));
    await settle();
    expect(find.byType(ChatScreen), findsNothing, reason: 'back to the computer');
    expect(find.byType(RigHost, skipOffstage: false), findsOneWidget, reason: 'not a second computer');
    expect(find.byType(RigScreen), findsOneWidget, reason: 'on its page');
    expect(find.byType(TilesScreen, skipOffstage: false), findsOneWidget);
    expect(opened, n, reason: 'one client per agent');

    // The hidden tiles do not touch the sidebar's selection: it stays on the rig page, poll after poll.
    final shown = panelShows.value;
    await tester.pump(const Duration(seconds: 12));
    expect(panelShows.value, shown, reason: 'the hidden enlarged tile did not take the selection back');
    await tester.tap(find.byWidgetPredicate((w) => w is RigDetailsButton && w.label == 'Details')); // selected on the page: back to the tiles
    await settle();
    expect(find.byType(TilesScreen), findsOneWidget);
    expect(opened, n, reason: 'still one client per agent after the whole round trip');

    // A chat over the host with another page between: Terminal still enlarges the tile, with nothing opened.
    tester.state<NavigatorState>(find.byType(Navigator).last).push(
        MaterialPageRoute<void>(builder: (_) => ChatScreen(rigName: 'conveyor', seat: seatFromFixture('r-conveyor', 'lead'), asChat: true)));
    await settle();
    await tester.tap(find.descendant(of: find.byType(AgentHeader), matching: find.text('Switch to terminal')));
    await settle();
    expect(find.byType(TerminalScreen), findsNothing);
    expect(opened, n);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the Mac chat has the same dock as the terminal, with the toggle in the agent row, the phone chat has the panels strip',
      (tester) async {
    final store = await installFakes();
    Future<void> open(double width) async {
      await tester.binding.setSurfaceSize(Size(width, 900));
      await tester.pumpWidget(MaterialApp(
          home: phone(store, ChatScreen(rigName: 'conveyor', seat: seatFromFixture('r-conveyor', 'lead'), asChat: true), width: width, height: 900)));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }

    addTearDown(() => tester.binding.setSurfaceSize(null));
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    await open(1400);
    expect(find.byType(AgentPanelDock), findsOneWidget, reason: 'the dock beside the chat');
    expect(find.descendant(of: find.byType(AgentHeader), matching: find.byType(AgentInfoButton)), findsOneWidget,
        reason: 'the toggle in the agent row');
    expect(find.byType(PanelPreviewHost), findsOneWidget);
    expect(tester.widget<AgentPanelDock>(find.byType(AgentPanelDock)).seat.logicalId, 'lead');
    final toggle = tester.getRect(find.byType(AgentInfoButton));
    expect(toggle.right, lessThan(tester.getRect(find.byTooltip('Menu')).left), reason: 'toggle and ⋯ hug the right, ⋯ last');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));

    isDesktop = false;
    await open(390);
    expect(find.byType(AgentPanelDock), findsNothing, reason: 'no dock on a phone');
    expect(find.byType(SessionPills), findsOneWidget);
    expect(find.byType(PanelsStrip), findsNothing, reason: 'the chat already has its pills over the composer: one band, not two');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('in a rig\'s chat the tab of an agent with no chat (a Codex one) opens its enlarged tile in the rig\'s host, with the rig row, not a bare terminal screen',
      (tester) async {
    final store = await installFakes();
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    debugOpenTerminal = (h, t) async => FakeTerminal('view');
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        home: phone(store, ChatScreen(rigName: 'conveyor', seat: seatFromFixture('r-conveyor', 'lead'), asChat: true), width: 1400, height: 900)));
    for (var i = 0; i < 12 && find.descendant(of: find.byType(SeatSwitcher), matching: find.text('impl')).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    final tab = find.descendant(of: find.byType(SeatSwitcher), matching: find.text('impl'));
    expect(tab, findsOneWidget, reason: 'the team\'s agents are tabs');
    await tester.tap(tab);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TerminalScreen), findsNothing, reason: 'no bare terminal screen');
    expect(find.byType(RigHost), findsOneWidget, reason: 'the team\'s computer');
    expect(find.byTooltip('Team options'), findsOneWidget, reason: 'with the team row');
    expect(find.byType(AgentHeader), findsOneWidget, reason: 'and impl\'s agent row: its tile is enlarged');
    expect(find.descendant(of: find.byType(AgentHeader), matching: find.text('impl')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('desktop: a tile per running agent; a double click enlarges one, another shrinks it back', (tester) async {
    final store = await installFakes();
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    final resizes = <String>[];
    var opened = 0;
    debugOpenTerminal = (h, t) async {
      opened++;
      return _Recording(resizes);
    };
    final rig = rigFromFixture('r-conveyor');
    final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
    final n = seats.where((s) => s.isAgent && s.state != SeatState.stopped).length;
    expect(n, greaterThan(1));
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: phone(store, TilesScreen(rig: rig, seats: seats, projectName: 'app'))));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(TerminalView), findsNWidgets(n));
    expect(resizes, hasLength(n), reason: 'each tile reflows its agent\'s window to the tile');
    final sizes = [for (final v in tester.widgetList<TerminalView>(find.byType(TerminalView))) v.textStyle.fontSize];
    expect(sizes, everyElement(12.0), reason: 'tiles use the terminal\'s readable font');
    expect(find.byType(StatusIcon), findsNWidgets(n), reason: 'each tile bar has the agent mark, the runtime logo in the state colour');
    // The bar's name: kText / 600, amber when it needs you, else ink.
    final working = seats.firstWhere((s) => s.state == SeatState.working);
    final name = tester.widget<Text>(find.text(working.logicalId));
    expect(name.style?.fontWeight, FontWeight.w600);
    expect(name.style?.fontSize, kText);
    expect(tester.getSize(find.ancestor(of: find.text(working.logicalId), matching: find.byType(Container)).first).height, 36, reason: 'the bar is 36 high: the 28 px row and 4 px above and below');

    Future<void> doubleClick() async {
      final at = tester.getCenter(find.byType(TerminalView).first);
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 100));
      // Mid-flight the tile is on its way and the rest still show, fading; nothing reconnects.
      expect(find.byType(TerminalView), findsNWidgets(n));
      expect(opened, n);
      await tester.pump(const Duration(milliseconds: 300));
    }

    int cols(String size) => int.parse(size.split('x').first);
    final small = cols(resizes.last);
    resizes.clear();
    await doubleClick();
    expect(find.byType(TerminalView), findsOneWidget);
    expect(opened, n, reason: 'enlarging resizes the tile\'s own client; a second one would fight it for the window');
    expect(cols(resizes.last), greaterThan(small), reason: 'the enlarged tile reflows the window to its size, less the dock');
    expect(find.byType(AgentPanelDock), findsOneWidget, reason: 'the enlarged tile has the full terminal\'s panels');
    expect(find.byType(AgentInfoButton), findsOneWidget);
    expect(find.textContaining('app › '), findsOneWidget, reason: 'enlarged, the project and team stay in sight (the agent row\'s line)');
    await tester.pump(const Duration(milliseconds: 400));
    await doubleClick();
    expect(find.byType(TerminalView), findsNWidgets(n));
    expect(find.byType(AgentPanelDock), findsNothing);
    expect(find.byType(AgentInfoButton), findsNothing);
    expect(opened, n);
    expect(cols(resizes.last), small, reason: 'shrinking reflows it back');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  test('a running rig opens as tiles on desktop, and as its details on the phone (an agent as its chat), never the tiles', () {
    final rig = rigFromFixture('r-conveyor');
    final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
    final r = RigWithSeats(rig, seats);
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    expect(rigHome(r, 'app'), isA<RigHost>());
    isDesktop = false;
    expect(rigHome(r, 'app'), isA<RigScreen>(), reason: 'a plain team tap on the phone: its details');
    final lead = seats.firstWhere((s) => s.isClaude && TilesScreen.tiled(s));
    final chat = rigHome(r, 'app', enlarge: lead.logicalId);
    expect(chat, isA<ChatScreen>(), reason: 'an agent: its chat');
    expect((chat as ChatScreen).seat.logicalId, lead.logicalId);
  });

  testWidgets('a tile header with room shows the model after the rig; with none, the rig alone (whole or not at all)', (tester) async {
    final store = await installFakes();
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    debugOpenTerminal = (h, t) async => _Recording(<String>[]);
    final rig = rigFromFixture('r-conveyor');
    final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: phone(store, TilesScreen(rig: rig, seats: seats, projectName: 'app'))));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('conveyor  ·  gpt-5', findRichText: true), findsWidgets, reason: 'impl runs gpt-5: its tile header says so');
    expect(find.textContaining('conveyor  ·  Opus 5.5', findRichText: true), findsWidgets, reason: 'the lead is observed on Opus 5.5');
  });

  testWidgets('desktop: a right click on a tile does nothing; its ⋯ opens the agent list, the one the header has', (tester) async {
    final store = await installFakes();
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    debugOpenTerminal = (h, t) async => _Recording(<String>[]);
    final rig = rigFromFixture('r-conveyor');
    final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: phone(store, TilesScreen(rig: rig, seats: seats, projectName: 'app'))));
    await tester.pump(const Duration(milliseconds: 300));

    final mouse = await tester.startGesture(tester.getCenter(find.byType(TerminalView).first),
        kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await mouse.up();
    await tester.pumpAndSettle();
    expect(find.byType(MenuItemButton), findsNothing, reason: 'no menu');
    expect(find.byType(BottomSheet), findsNothing, reason: 'no sheet');

    expect(find.byTooltip(RegExp('Actions for ')), findsWidgets, reason: 'a ⋯ on each tile');
    trackMenuAnchor();
    final button = tester.getRect(find.byTooltip(RegExp('Actions for ')).first);
    await tester.tap(find.byTooltip(RegExp('Actions for ')).first);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(MenuItemButton, 'Open as terminal'), findsOneWidget);
    // Under the tile's ⋯, not at the window's top left (the popup is 260 wide with a 4dp padding and the border inside).
    final item = tester.getRect(find.byType(MenuItemButton).first);
    expect(item.top - 5, closeTo(button.bottom + 4, 2), reason: 'just under the button');
    final onLeft = (item.left - 5 - button.left).abs() <= 2, onRight = (item.right + 5 - button.right).abs() <= 2;
    expect(onLeft || onRight, isTrue, reason: 'the menu\'s left or right edge is the button\'s ($item under $button)');
    expect(find.widgetWithText(MenuItemButton, 'Agent details'), findsOneWidget);
    expect(find.widgetWithText(MenuItemButton, 'Reconnect'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('desktop: on every tile the bar\'s right group (%, toggle, ⋯) sits on the tile\'s right edge, with the 4 px inset and the border', (tester) async {
    final store = await installFakes();
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    debugOpenTerminal = (h, t) async => _Recording(<String>[]);
    final rig = rigFromFixture('r-conveyor');
    final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
    // 1400 and 700: wide tiles; 380 and 330: tiles of about 180 and 155 px (the three-column case), where the toggle and the % make way for the ⋯.
    // The page header's title row (kit.dart) still overflows at these narrow windows (a separate matter): overflow reports are not this
    // test's. A bar that overflowed would push the ⋯ past the tile's edge, which the expectations below catch.
    final onError = FlutterError.onError;
    FlutterError.onError = (d) {
      if (!d.toString().contains('RenderFlex overflowed')) onError?.call(d);
    };
    addTearDown(() => FlutterError.onError = onError);
    for (final width in [1400.0, 700.0, 380.0, 330.0]) {
      await tester.binding.setSurfaceSize(Size(width, 900));
      await tester.pumpWidget(MaterialApp(home: phone(store, TilesScreen(rig: rig, seats: seats, projectName: 'app'))));
      await tester.pump(const Duration(milliseconds: 300));
      final menus = find.byTooltip(RegExp('Actions for '));
      expect(menus, findsWidgets);
      for (final m in menus.evaluate()) {
        final button = tester.getRect(find.byWidget(m.widget));
        final tile = tester.getRect(find.ancestor(of: find.byWidget(m.widget), matching: find.byType(ClipRect)).first);
        expect(tile.right - button.right, closeTo(4, 1), reason: 'the ⋯ ends 4 px inside the tile at $width ($button in $tile)');
        expect(button.left, greaterThanOrEqualTo(tile.left), reason: 'the ⋯ is whole inside the tile at $width');
        if (width < 400) expect(tile.width, lessThan(200), reason: 'a narrow tile');
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    }
    addTearDown(() => tester.binding.setSurfaceSize(null));
  });

  testWidgets('desktop: a tile\'s bar shows its image and file counts (a tap enlarges it on that dock tab); a narrow tile lists them in its ⋯',
      (tester) async {
    final store = await installFakes();
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    agentPanelsFile = () async => null;
    addTearDown(() => agentDockTab.value = DockTab.info);
    debugOpenTerminal = (h, t) async => _Recording(<String>[]);
    final now = DateTime.now();
    final cache = _MediaCache([
      RigMedia('image', '/w/a.png', null, now, 'k'),
      RigMedia('image', '/w/b.png', null, now, 'k'),
      RigMedia('file', '/w/c.dart', null, now, 'k'),
    ]);
    chatCache = cache;
    addTearDown(() async {
      chatCache = null;
      await cache.close();
    });
    // As in the right-group test: the page header's title row overflows at the narrow window, not this test's.
    final onError = FlutterError.onError;
    FlutterError.onError = (d) {
      if (!d.toString().contains('RenderFlex overflowed')) onError?.call(d);
    };
    addTearDown(() => FlutterError.onError = onError);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final rig = rigFromFixture('r-conveyor');
    final seats = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
    Future<void> open(double width) async {
      await tester.binding.setSurfaceSize(Size(width, 900));
      await tester.pumpWidget(MaterialApp(home: phone(store, TilesScreen(rig: rig, seats: seats, projectName: 'app'))));
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> close() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    }

    await open(1400);
    final tiles = find.byTooltip(RegExp('Actions for ')).evaluate().length;
    expect(find.bySemanticsLabel('2 images'), findsNWidgets(tiles), reason: 'on every tile');
    expect(find.bySemanticsLabel('1 file changed'), findsNWidgets(tiles));
    expect(find.byType(AgentHeader), findsNothing);
    await tester.tap(find.bySemanticsLabel('2 images').first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(agentDockTab.value, DockTab.images, reason: 'the dock opens on Images');
    expect(find.byType(AgentHeader), findsOneWidget, reason: 'the tile enlarged');
    await close();

    // About 155 px tiles: no room for the counts, so the ⋯ lists them, and the ⋯ stays whole.
    await open(330);
    expect(find.bySemanticsLabel('2 images'), findsNothing);
    final button = find.byTooltip(RegExp('Actions for ')).first;
    final tile = tester.getRect(find.ancestor(of: button, matching: find.byType(ClipRect)).first);
    expect(tile.right - tester.getRect(button).right, closeTo(4, 1), reason: 'the ⋯ still ends 4 px inside the tile');
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(MenuItemButton, 'Images 2'), findsOneWidget);
    await tester.tap(find.widgetWithText(MenuItemButton, 'Files changed 1'));
    await tester.pumpAndSettle();
    expect(agentDockTab.value, DockTab.files, reason: 'the dock opens on Files');
    expect(find.byType(AgentHeader), findsOneWidget, reason: 'the tile enlarged');
    await close();
  });
}

/// The cache's media, the same for every chat, as a plain stream: drift's live query leaves timers a widget test can't drain.
class _MediaCache extends ChatCache {
  _MediaCache(this.media) : super(NativeDatabase.memory());
  final List<RigMedia> media;
  @override
  Stream<List<RigMedia>> watchChatMedia(String hostId, String key) => Stream.multi((c) => c..add(media)..close());
}

class _Recording extends FakeTerminal {
  _Recording(this.resizes) : super('view');
  final List<String> resizes;
  @override
  void resize(int cols, int rows) => resizes.add('${cols}x$rows');
}

/// The number of routes on the navigator: a push adds one, a replace none.
class _Depth extends NavigatorObserver {
  int count = 0;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => count++;
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => count--;
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => count--;
}
