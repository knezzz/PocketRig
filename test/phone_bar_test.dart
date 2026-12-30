import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/press.dart' show Press, press;
import 'package:pocket_rig/main.dart' show AppScope;
import 'package:pocket_rig/ui/desktop_shell.dart' show AppShell;
import 'package:pocket_rig/ui/hosts_screen.dart' show HostsScreen;
import 'package:pocket_rig/ui/news.dart' show NewsScreen;
import 'package:pocket_rig/ui/recent_screen.dart' show RecentScreen;
import 'package:pocket_rig/ui/rigs_home.dart' show RigsHome;
import 'package:pocket_rig/ui/theme.dart' show Tokens, buildTheme;

import 'golden/fixtures.dart';

void main() {
  testWidgets('phone: a bottom bar with Home, Needs you (its count), News and Settings; each is the bottom of the panel; none on a wide window',
      (tester) async {
    final store = await installFakes();
    pressFiles = {};
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppScope(store: store, child: MaterialApp(theme: buildTheme(Tokens.light, Brightness.light), home: AppShell(key: UniqueKey()))));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final bar = find.byType(NavigationBar);
    expect(bar, findsOneWidget);
    for (final label in ['Home', 'Needs you', 'News', 'Settings']) {
      expect(find.descendant(of: bar, matching: find.text(label)), findsOneWidget, reason: label);
    }
    expect(tester.widget<NavigationBar>(bar).selectedIndex, 1, reason: 'the app opens on Needs you');
    expect(find.byType(RecentScreen), findsOneWidget);
    final pill = find.descendant(of: bar, matching: find.text('3'));
    expect(pill, findsOneWidget, reason: 'the count of what waits on you');
    const k = Tokens.light;
    final box = tester.widget<Container>(find.ancestor(of: pill, matching: find.byType(Container)).first);
    expect((box.decoration! as BoxDecoration).color, k.waitFill, reason: 'amber, not red');
    expect(tester.widget<Text>(pill).style!.color, k.wait);
    expect(find.descendant(of: bar, matching: find.byIcon(Icons.tune)), findsOneWidget, reason: 'Settings is the sliders icon');
    expect(find.byTooltip(RegExp('^Menu')), findsNothing, reason: 'the bar carries the count; no menu button on a tab');
    expect(find.byKey(const ValueKey('drawer-lip')), findsNothing);
    expect(tester.widget<Text>(find.descendant(of: bar, matching: find.text('Needs you'))).style!.color, k.accent, reason: 'selected: accent');
    expect(tester.widget<Text>(find.descendant(of: bar, matching: find.text('Home'))).style!.color, k.muted, reason: 'unselected: text2');

    await tester.tap(find.descendant(of: bar, matching: find.text('Settings')));
    await tester.pumpAndSettle();
    expect(find.byType(HostsScreen), findsOneWidget);
    expect(tester.widget<NavigationBar>(bar).selectedIndex, 3);

    await tester.tap(find.descendant(of: bar, matching: find.text('News')));
    await tester.pumpAndSettle();
    expect(find.byType(NewsScreen), findsOneWidget);
    expect(find.byIcon(Icons.chevron_left), findsNothing, reason: 'a tab root');
    expect(find.text('No recent posts'), findsOneWidget, reason: 'there with no posts too');
    expect(tester.widget<NavigationBar>(bar).selectedIndex, 2);

    // Home's See all is the same tab, not another list on top.
    addNewsPosts();
    press = Press(); // as a minute later: the tab has only just read
    await tester.tap(find.descendant(of: bar, matching: find.text('Home')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('See all'));
    await tester.pumpAndSettle();
    expect(find.byType(NewsScreen), findsOneWidget);
    expect(find.byType(RigsHome), findsNothing);
    expect(tester.widget<NavigationBar>(bar).selectedIndex, 2);

    await tester.tap(find.descendant(of: bar, matching: find.text('Home')));
    await tester.pumpAndSettle();
    expect(find.byType(RigsHome), findsOneWidget);
    expect(find.byType(HostsScreen), findsNothing, reason: 'a tab replaces the last: nothing stays under it');
    expect(tester.widget<NavigationBar>(bar).selectedIndex, 0);

    tester.view.physicalSize = const Size(1280, 800);
    await tester.pumpWidget(AppScope(store: store, child: MaterialApp(theme: buildTheme(Tokens.light, Brightness.light), home: AppShell(key: UniqueKey()))));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(NavigationBar), findsNothing, reason: 'a wide window has the sidebar');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
