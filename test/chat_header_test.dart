import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/agent_header.dart';
import 'package:pocket_rig/data/git_status.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/ui/status_shape.dart' show StatusIcon;
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/chat/chat_header.dart';
import 'package:pocket_rig/ui/chat/git_cards.dart';

import 'golden/fixtures.dart';

/// The chat's header is set up once (chatAgentHeader), for the single chat and the rig's paged chat.
void main() {
  testWidgets('title, mono subtitle, Menu, then the seat tabs over the git bar with 4 between; either one alone has no gap; neither, no bottom', (tester) async {
    final store = await installFakes();
    final seat = Seat(rigId: 'r', logicalId: 'lead', sessionName: 'lead@r', runtime: 'claude-code');
    final git = GitStatus(branch: 'main', root: '/w', changedFiles: 1);
    var opened = 0;
    Future<void> show({GitStatus? g, Widget? tabs}) => tester.pumpWidget(AppScope(
        store: store,
        child: MaterialApp(
            home: Scaffold(
                body: Builder(
                    builder: (c) => chatAgentHeader(c,
                        seat: seat, title: 'lead', subtitle: 'conveyor · app', onMenu: () {}, onSwitch: () {}, git: g, onGit: (_) => opened++, tabs: tabs))))));
    final tabs = Container(key: const ValueKey('tabs'), height: 30);
    await show(g: git, tabs: tabs);
    await tester.pump();
    expect(find.text('lead'), findsWidgets);
    expect(find.text('conveyor · app'), findsOneWidget);
    expect(find.byTooltip('Menu'), findsOneWidget);
    final tabsBox = tester.getRect(find.byKey(const ValueKey('tabs')));
    final bar = tester.getRect(find.byType(GitBar));
    expect(bar.top, tabsBox.bottom, reason: 'the git line right under the tabs');
    expect(tabsBox.width, tester.getSize(find.byType(AgentHeader)).width, reason: 'a phone\'s tabs run edge to edge');
    expect(bar.height, lessThanOrEqualTo(36), reason: 'one plain line');
    await tester.tap(find.byType(GitBar));
    expect(opened, 1, reason: 'the git sheet callback gets the status');
    await show(g: git);
    await tester.pump();
    expect(find.byType(GitBar), findsOneWidget);
    expect(find.byKey(const ValueKey('tabs')), findsNothing);
    await show(tabs: tabs);
    await tester.pump();
    expect(find.byType(GitBar), findsNothing, reason: 'not a repo: no git bar');
    expect(find.byKey(const ValueKey('tabs')), findsOneWidget);
    await show();
    await tester.pump();
    expect(find.byType(GitBar), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Mac team chat with agent tabs: no git line under them (the rig bar above says it)', (tester) async {
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    final store = await installFakes();
    final seat = Seat(rigId: 'r', logicalId: 'lead', sessionName: 'lead@r', runtime: 'claude-code');
    await tester.binding.setSurfaceSize(const Size(1000, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(AppScope(
        store: store,
        child: MaterialApp(
            home: Scaffold(
                body: Builder(
                    builder: (c) => chatAgentHeader(c,
                        seat: seat, title: 'lead', subtitle: 'c', onMenu: () {}, onSwitch: () {}, git: GitStatus(branch: 'main', root: '/w', changedFiles: 1), onGit: (_) {}, tabs: const SizedBox(height: 30)))))));
    await tester.pump();
    expect(find.byType(GitBar), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the Mac chat header marks the team\'s main agent with the star after its name', (tester) async {
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    final store = await installFakes();
    final seat = Seat(rigId: 'r', logicalId: 'lead', sessionName: 'lead@r', runtime: 'claude-code')..isMain = true;
    await tester.binding.setSurfaceSize(const Size(1000, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(AppScope(store: store, child: MaterialApp(home: Scaffold(body: Builder(builder: (c) => chatAgentHeader(c, seat: seat, title: 'lead', subtitle: 'c', onMenu: () {}, onSwitch: () {}, git: null, onGit: (_) {}))))));
    await tester.pump();
    expect(find.byIcon(Icons.star_rounded), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final back in [false, true]) {
    testWidgets('Mac with no agent tabs${back ? ', with a Back arrow' : ''}: the git line starts under the agent\'s logo', (tester) async {
      isDesktop = true;
      addTearDown(() => isDesktop = false);
      final store = await installFakes();
      await tester.binding.setSurfaceSize(const Size(1000, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final seat = Seat(rigId: 'r', logicalId: 'lead', sessionName: 'lead@r', runtime: 'claude-code');
      final page = Scaffold(
          body: Builder(
              builder: (c) => chatAgentHeader(c,
                  seat: seat, title: 'lead', subtitle: 'app', onMenu: () {}, onSwitch: () {}, git: GitStatus(branch: 'main', root: '/w', changedFiles: 1), onGit: (_) {})));
      final nav = GlobalKey<NavigatorState>();
      // The Mac's own density, which sizes the Back button.
      await tester.pumpWidget(AppScope(
          store: store,
          child: MaterialApp(
              navigatorKey: nav,
              theme: ThemeData(platform: TargetPlatform.macOS, visualDensity: VisualDensity.compact),
              home: back ? const SizedBox() : page)));
      if (back) nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => page));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Back'), back ? findsOneWidget : findsNothing);
      expect(tester.getRect(find.byType(GitBar)).left, tester.getRect(find.byType(StatusIcon)).left + 8);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
