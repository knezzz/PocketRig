import 'package:flutter/material.dart';
import 'package:pocket_rig/ui/project_tile.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/models.dart' show Project;
import 'package:pocket_rig/ui/progress_bar.dart' show ContextBar;
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/data/host_store.dart' show HostStore;
import 'package:pocket_rig/data/chat_cache.dart' show chatKey;
import 'package:pocket_rig/ui/app_icon.dart';
import 'package:pocket_rig/ui/desktop_shell.dart' show AppShell;
import 'package:pocket_rig/ui/needs_you_banner.dart' show inboxRequests;
import 'package:pocket_rig/ui/home_body.dart';
import 'package:pocket_rig/ui/inbox/needs_you_card.dart' show NeedsYouCard;
import 'package:pocket_rig/ui/rigs_home.dart';
import 'package:pocket_rig/ui/kit.dart' show AgentRow;
import 'package:pocket_rig/ui/status_shape.dart';
import 'package:pocket_rig/ui/main_agent_card.dart';
import 'package:pocket_rig/ui/theme.dart' show Tokens, buildTheme;

import 'app_icon_finders.dart';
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

  testWidgets('Rigs home: every host, its projects with their rigs as cards of agent rows (no rig badge), then what runs '
      'outside a rig; the strip leads to the Inbox', (tester) async {
    final store = await installFakes();
    showLoose = true;
    await pumpCards(tester, store);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final home = find.byKey(const ValueKey('rigs-cards'));
    Finder inHome(Finder f) => find.descendant(of: home, matching: f);
    expect(home, findsOneWidget, reason: 'the Teams home is the start screen');
    expect(inHome(find.text('homelab')), findsOneWidget, reason: 'a computer header when there are several computers');
    expect(inHome(find.text('app')), findsOneWidget, reason: 'its project, with its path');
    expect(inHome(find.byType(ProjectTile)), findsWidgets, reason: 'a project is its letter tile');
    // An empty project, or one with only stopped rigs (loyalty), is not on the home at all.
    await tester.scrollUntilVisible(inHome(find.text('site')), 200, scrollable: inHome(find.byType(Scrollable)).first);
    expect(inHome(find.text('loyalty')).hitTestable(), findsNothing);
    await tester.drag(inHome(find.byType(ListView)).first, const Offset(0, 3000));
    await tester.pump();
    expect(inHome(find.text('~/code/app')), findsOneWidget, reason: 'the path in the computer\'s ~ form, not /Users/…');
    expect(inHome(find.textContaining('/Users/')), findsNothing);
    expect(inHome(find.text('conveyor')), findsOneWidget, reason: 'the team as a card');
    expect(inHome(find.byType(AgentRow)), findsWidgets, reason: 'its agents as rows');
    expect(inHome(agentIcon()), findsWidgets);
    expect(find.descendant(of: inHome(find.byType(AgentRow)).first, matching: appIcon(AppIconKind.rig)), findsNothing,
        reason: 'no rig badge inside the rig\'s own card');

    // No tabs: one list; the strip leads to the Inbox.
    expect(inHome(find.byType(TabBar)), findsNothing, reason: 'no All / Needs you / Working tabs');
    expect(inHome(find.textContaining('need you')), findsOneWidget);

    await tester.scrollUntilVisible(inHome(find.text('scratch')), 200, scrollable: inHome(find.byType(Scrollable)).first);
    expect(inHome(find.text('scratch')), findsOneWidget, reason: 'an agent outside a team, directly under the project');
    await tester.drag(inHome(find.byType(ListView)).first, const Offset(0, 3000));
    await tester.pump();

    final asked = inboxRequests.value;
    await tester.tap(inHome(find.textContaining('Answer')));
    expect(inboxRequests.value, asked + 1, reason: 'the strip asks the shell to open the Inbox');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a row\'s context bar ends its first line (one width, the % beside it), and its second line says what the agent '
      'last did when the chat log is cached, else its state', (tester) async {
    final store = await installFakes();
    await pumpCards(tester, store);
    final feed = fleet.feedFor(homelab);
    for (var i = 0; i < 5 && feed.rigs.isEmpty; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final impl = feed.rigs.firstWhere((r) => r.rig.name == 'conveyor').seats.firstWhere((s) => s.logicalId == 'impl');
    final lead = feed.rigs.firstWhere((r) => r.rig.name == 'conveyor').seats.firstWhere((s) => s.logicalId == 'lead');
    feed.lastMessages = {
      chatKey(impl): LastMessage(text: 'Done with the kit', fromUser: false, tool: 'Edit lib/ui/kit.dart'),
      chatKey(lead): LastMessage(text: 'I would like to push this to main.', fromUser: false),
    };
    fleet.toggleRig('r:${homelab.id}|r-conveyor', allShown: false);
    await tester.pump(const Duration(seconds: 1));
    final home = find.byKey(const ValueKey('rigs-cards'));
    expect(find.descendant(of: home, matching: find.text('Edit lib/ui/kit.dart')), findsOneWidget, reason: 'the newest tool call');
    expect(find.descendant(of: home, matching: find.text('working · now')), findsNothing, reason: 'in place of the state words');
    // Every bar is 56 wide, under its row's age, and ends at one x; each % sits right of its bar.
    final bars = find.descendant(of: home, matching: find.byType(ContextBar));
    expect(bars, findsWidgets);
    final rights = {for (final e in bars.evaluate()) tester.getRect(find.byWidget(e.widget)).right.round()};
    expect(rights.length, 1, reason: 'one x for every bar: $rights');
    final lefts = {for (final e in bars.evaluate()) tester.getRect(find.byWidget(e.widget)).left.round()};
    expect(lefts.length, 1, reason: 'and every bar starts at one x, whatever the age beside it says: $lefts');
    for (final e in bars.evaluate()) {
      expect(tester.getSize(find.byWidget(e.widget)).width, 56);
    }
    expect(find.descendant(of: home, matching: find.text('62%')), findsOneWidget);
    // A waiting agent has the triangle, with what it said under its name.
    expect(find.descendant(of: home, matching: find.byWidgetPredicate((w) => w is StatusShape && w.status == Status.needsYou)), findsWidgets);
    expect(find.descendant(of: home, matching: find.text('I would like to push this to main.')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the host filter is the kit pill; it opens the app menu and narrows the Rigs home to one host', (tester) async {
    final store = await installFakes();
    await pumpCards(tester, store);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final home = find.byKey(const ValueKey('rigs-cards'));
    final pill = find.widgetWithText(OutlinedButton, 'All computers ▾');
    expect(pill, findsOneWidget);
    expect(find.descendant(of: home, matching: find.text('homelab')), findsOneWidget);
    await tester.tap(pill);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('homelab').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.widgetWithText(OutlinedButton, 'homelab ▾'), findsOneWidget, reason: 'the pill names the host now shown');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('at 320 the Teams title is never cut: the host picker shrinks to an icon, and it still opens the host list', (tester) async {
    final store = await installFakes();
    expect(store.hosts.length, greaterThan(1));
    tester.view.physicalSize = const Size(320, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: ThemeData(extensions: const [Tokens.dark]), home: phone(store, const RigsHome())));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    final title = find.descendant(of: find.byKey(const ValueKey('rigs-bar')), matching: find.text('Home'));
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

  testWidgets('Mac Home: the summary, the agents working now (newest first), and the projects as cards; no card list, no Inbox column', (tester) async {
    final store = await installFakes();
    AppShell.debugStartOnTeams = true;
    await pumpDesktop(tester, store);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final home = find.byKey(const ValueKey('rigs-cards'));
    expect(home, findsOneWidget);
    expect(find.descendant(of: home, matching: find.byType(WorkingNowCard)), findsOneWidget);
    expect(find.descendant(of: home, matching: find.text('Working now')), findsOneWidget);
    expect(find.descendant(of: home, matching: find.byType(ProjectCard)), findsWidgets);
    expect(find.descendant(of: home, matching: find.text('Projects')), findsOneWidget);
    expect(find.descendant(of: home, matching: find.textContaining('working')), findsWidgets, reason: 'the summary and the cards\' lines');
    expect(find.descendant(of: home, matching: find.text('Home')), findsOneWidget);
    expect(find.descendant(of: home, matching: find.byTooltip('More')), findsOneWidget, reason: 'the header has More, not the computers picker and +');
    expect(find.descendant(of: home, matching: find.widgetWithText(OutlinedButton, 'All computers ▾')), findsNothing);
    expect(find.descendant(of: home, matching: find.text('See all')), findsOneWidget, reason: 'Working now links to the Dashboard');
    expect(find.descendant(of: home, matching: find.byType(NeedsYouCard)), findsWidgets, reason: 'the asks are answerable on the Home');
    expect(find.descendant(of: home, matching: find.textContaining('agents need you')), findsNothing, reason: 'one word for the count: N need you');
    expect(find.descendant(of: home, matching: find.byType(AgentRow)), findsNothing, reason: 'the agents are rows of Working now, not cards of rows');
    expect(find.text('Open ›'), findsNothing, reason: 'the Inbox column is gone from the Home');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
