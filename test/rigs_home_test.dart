import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/models.dart' show Project;
import 'package:pocket_rig/data/host_store.dart' show HostStore;
import 'package:pocket_rig/ui/desktop_shell.dart' show AppShell;
import 'package:pocket_rig/ui/needs_you_banner.dart' show inboxRequests;
import 'package:pocket_rig/ui/home_body.dart';
import 'package:pocket_rig/ui/team_grid.dart' show TeamGrid;
import 'package:pocket_rig/ui/inbox/needs_you_card.dart' show NeedsYouCard;
import 'package:pocket_rig/ui/rigs_home.dart';
import 'package:pocket_rig/ui/kit.dart' show AgentRow;
import 'package:pocket_rig/ui/main_agent_card.dart';
import 'package:pocket_rig/ui/theme.dart' show Tokens, buildTheme;

import 'desktop_test.dart' show pumpDesktop;
import 'golden/fixtures.dart';

/// The phone's Home (the cards): the Mac's is the canvas page ([HomeBody] widgets), tested below.
Future<void> pumpCards(WidgetTester tester, HostStore store) async {
  tester.view.physicalSize = const Size(600, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: buildTheme(Tokens.light, Brightness.light), home: phone(store, const RigsHome(), width: 600, height: 1200)));
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  test('a project is named as the sidebar lists it, whether or not it is pinned or has a rig; only agents with no folder are '
      '"not a known project"', () {
    final derived = projectHeading(Project(path: '/Users/me/code/app'));
    expect((derived.title, derived.sub, derived.unknown), ('app', '~/code/app', false), reason: 'a folder agents run in is a project');
    final pinned = projectHeading(Project(path: '/Users/me/code/site', pinned: true));
    expect((pinned.title, pinned.sub, pinned.unknown), ('site', '~/code/site', false));
    final none = projectHeading(Project(path: '(no folder)'));
    expect((none.title, none.sub, none.unknown), ('No folder', 'not a known project', true));
  });

  test('a home directory shows as ~ (macOS and Linux)', () {
    expect(tildePath('/Users/me/code/app'), '~/code/app');
    expect(tildePath('/home/me/x'), '~/x');
    expect(tildePath('/srv/app'), '/srv/app');
    expect(tildePath('~/notes'), '~/notes');
  });

  testWidgets('phone Home: the title and the + (New), then a card per project with its teams, agents outside a team and shells as 48 px rows', (tester) async {
    final store = await installFakes();
    showLoose = true;
    await pumpCards(tester, store);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final home = find.byKey(const ValueKey('rigs-cards'));
    Finder inHome(Finder f) => find.descendant(of: home, matching: f);
    expect(inHome(find.text('Home')), findsOneWidget);
    expect(inHome(find.byTooltip('New…')), findsOneWidget, reason: 'the accent + opens the New sheet');
    expect(inHome(find.byType(PhoneProjectCard)), findsWidgets, reason: 'a card per project');
    expect(inHome(find.text('app')), findsOneWidget);
    expect(inHome(find.text('conveyor')), findsOneWidget, reason: 'a team is a row of its project');
    expect(inHome(find.byType(TeamGrid)), findsWidgets, reason: 'with its grid icon');
    expect(tester.getSize(find.ancestor(of: inHome(find.text('conveyor')), matching: find.byType(HomeRow)).first).height, 48);
    expect(inHome(find.text('scratch')), findsOneWidget, reason: 'an agent outside a team is a row of its project');
    expect(inHome(find.byType(AgentRow)), findsNothing, reason: 'no per-agent rows inside a team: the team is one row');
    expect(inHome(find.textContaining('need you')), findsWidgets);
    final asked = inboxRequests.value;
    await tester.tap(inHome(find.textContaining('more need')).first, warnIfMissed: false);
    expect(inboxRequests.value, greaterThanOrEqualTo(asked));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the computers button opens the app menu and follows the pick', (tester) async {
    final store = await installFakes();
    await pumpCards(tester, store);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.tap(find.byTooltip('Computers: All computers'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('homelab').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byTooltip('Computers: homelab'), findsOneWidget, reason: 'the button names the computer now shown');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('at 320 the Home title is never cut: the host picker shrinks to an icon, and it still opens the host list', (tester) async {
    final store = await installFakes();
    expect(store.hosts.length, greaterThan(1));
    tester.view.physicalSize = const Size(320, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: ThemeData(extensions: const [Tokens.dark]), home: phone(store, const RigsHome())));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    final title = find.byKey(const ValueKey('rigs-bar'));
    expect(title, findsOneWidget);
    expect(tester.renderObject<RenderParagraph>(title).didExceedMaxLines, isFalse, reason: 'the title is whole');
    expect(find.widgetWithText(OutlinedButton, 'All computers ▾'), findsNothing, reason: 'an icon at this width');
    final sem = tester.ensureSemantics();
    await tester.pump();
    expect(tester.getSemantics(find.byTooltip('Computers: All computers')).tooltip, 'Computers: All computers', reason: 'what a screen reader speaks');
    final icon = find.byIcon(Icons.dns_outlined);
    expect(tester.getSize(find.ancestor(of: icon, matching: find.byType(IconButton))).shortestSide, greaterThanOrEqualTo(44));
    expect(find.byTooltip('Computers: All computers'), findsOneWidget, reason: 'spoken with the computer shown');
    await tester.tap(icon);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('All computers'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget, reason: 'the open list ticks the selected computer');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('homelab').last, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byTooltip('Computers: homelab'), findsOneWidget, reason: 'and follows the pick');
    sem.dispose();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('phone Home: one card per active team with a main agent, "<seat> · main of <team>", that opens the agent; none without', (tester) async {
    final store = await installFakes();
    markConveyorMain = true;
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Tokens.light, Brightness.light), home: phone(store, const RigsHome(), width: 390)));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byType(MainAgentCard), findsOneWidget, reason: 'conveyor is active and has a main agent');
    expect(find.textContaining('main of conveyor'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a Mac window whose Home is under 900 wide (1000 px window): the phone column with the sidebar, no bottom bar, capped at 720, left-aligned, one column of cards', (tester) async {
    final store = await installFakes();
    AppShell.debugStartOnTeams = true;
    await pumpDesktop(tester, store, width: 1000);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.byKey(const ValueKey('sidebar')), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    final cards = find.byType(PhoneProjectCard);
    expect(cards, findsWidgets);
    final rects = [for (final e in cards.evaluate()) tester.getRect(find.byWidget(e.widget))];
    expect({for (final r in rects) r.left}.length, 1, reason: 'one column');
    expect(rects.first.width, lessThanOrEqualTo(720));
    final panelLeft = tester.getRect(find.byKey(const ValueKey('rigs-cards'))).left;
    expect(rects.first.left - panelLeft, lessThan(40), reason: 'left-aligned under the header, not centred');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Mac Home: the summary, the agents working now (newest first), and the projects as cards; no card list, no Inbox column', (tester) async {
    final store = await installFakes();
    AppShell.debugStartOnTeams = true;
    await pumpDesktop(tester, store);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final home = find.byKey(const ValueKey('rigs-cards'));
    expect(home, findsOneWidget);
    // The header (title, summary, More) is above the refreshing page, in the same Home.
    final page = find.byType(RigsHome);
    expect(find.descendant(of: home, matching: find.byType(WorkingNowCard)), findsOneWidget);
    expect(find.descendant(of: home, matching: find.text('Working now')), findsOneWidget);
    expect(find.descendant(of: home, matching: find.byType(ProjectCard)), findsWidgets);
    expect(find.descendant(of: home, matching: find.text('Projects')), findsOneWidget);
    expect(find.descendant(of: page, matching: find.textContaining('working')), findsWidgets, reason: 'the summary and the cards\' lines');
    expect(find.descendant(of: page, matching: find.text('Home')), findsOneWidget);
    expect(find.descendant(of: page, matching: find.byTooltip('More')), findsOneWidget, reason: 'the header has More, not the computers picker and +');
    expect(find.descendant(of: page, matching: find.widgetWithText(OutlinedButton, 'All computers ▾')), findsNothing);
    expect(find.descendant(of: home, matching: find.text('See all')), findsNothing, reason: 'every working agent fits, so there is nothing to open');
    expect(find.descendant(of: home, matching: find.byType(NeedsYouCard)), findsWidgets, reason: 'the asks are answerable on the Home');
    expect(find.descendant(of: home, matching: find.textContaining('agents need you')), findsNothing, reason: 'one word for the count: N need you');
    expect(find.descendant(of: home, matching: find.byType(AgentRow)), findsNothing, reason: 'the agents are rows of Working now, not cards of rows');
    expect(find.text('Open ›'), findsNothing, reason: 'the Inbox column is gone from the Home');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Working now: See all opens the card in place to every working agent, Show less folds it; no button when all fit', (tester) async {
    Widget card(int n) => MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        home: Scaffold(body: SingleChildScrollView(child: WorkingNowCard(rows: [for (var i = 0; i < n; i++) WorkingRow(title: 'agent$i', sub: 'doing $i', onTap: () {})]))));
    await tester.pumpWidget(card(10));
    expect(find.text('agent9'), findsNothing);
    expect(find.text('+ 2 more working'), findsOneWidget);
    await tester.tap(find.text('See all'));
    await tester.pump();
    expect(find.text('agent9'), findsOneWidget);
    expect(find.text('+ 2 more working'), findsNothing);
    await tester.tap(find.text('Show less'));
    await tester.pump();
    expect(find.text('agent9'), findsNothing);
    await tester.pumpWidget(card(3));
    expect(find.text('See all'), findsNothing);
  });
}
