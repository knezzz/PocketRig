import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/desktop_shell.dart' show AppShell;
import 'package:pocket_rig/ui/reveal.dart';

import 'desktop_test.dart' show pumpDesktop;
import 'golden/fixtures.dart';

/// The home's host fold and the sidebar's project fold run through Reveal in both directions: part open 100 ms in.
void main() {
  Future<void> load(WidgetTester tester) async {
    final store = await installFakes();
    AppShell.debugStartOnInbox = false;
    await pumpDesktop(tester, store);
    for (var i = 0; i < 5 && find.text('conveyor').evaluate().length < 2; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
  }

  // The height of the nearest Reveal around the rig's name inside [area].
  double height(WidgetTester tester, Finder area) =>
      tester.getSize(find.ancestor(of: find.descendant(of: area, matching: find.text('conveyor')), matching: find.byType(Reveal)).first).height;

  testWidgets('the Rigs home host fold is part open 100 ms in, closing and opening, and whole after 200 ms', (tester) async {
    await load(tester);
    final cards = find.byKey(const ValueKey('rigs-cards'));
    final full = height(tester, cards);
    expect(full, greaterThan(100));
    await tester.tap(find.descendant(of: cards, matching: find.byTooltip('Fold homelab')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(height(tester, cards), inExclusiveRange(0, full), reason: 'closing: part way');
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.descendant(of: cards, matching: find.text('conveyor')), findsNothing);
    await tester.tap(find.descendant(of: cards, matching: find.byTooltip('Unfold homelab')));
    await tester.pump();
    expect(height(tester, cards), 0, reason: 'opening: the cards are built a frame before they grow, at no height');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(height(tester, cards), inExclusiveRange(0, full), reason: 'opening: part way, not in one frame');
    await tester.pump(const Duration(milliseconds: 150));
    expect(height(tester, cards), full);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the sidebar project fold (the chevron) is part open 100 ms in, closing and opening', (tester) async {
    await load(tester);
    final sidebar = find.byKey(const ValueKey('sidebar'));
    final key = Fleet.folderKey(homelab, '/Users/me/code/app');
    fleet.setView(key, RigView.all);
    await tester.pump(const Duration(milliseconds: 300));
    final full = height(tester, sidebar);
    // Three taps: all > collapsed.
    await tester.tap(find.descendant(of: sidebar, matching: find.byTooltip('app showing all agents')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(height(tester, sidebar), inExclusiveRange(0, full), reason: 'closing: part way, the rows still there');
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.descendant(of: sidebar, matching: find.text('conveyor')), findsNothing);
    await tester.tap(find.descendant(of: sidebar, matching: find.byTooltip('app collapsed')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(height(tester, sidebar), inExclusiveRange(0, full), reason: 'opening: part way, not in one frame');
    await tester.pump(const Duration(milliseconds: 150));
    expect(height(tester, sidebar), greaterThan(0));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('reduced motion: both folds are instant', (tester) async {
    await load(tester);
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pump();
    final cards = find.byKey(const ValueKey('rigs-cards'));
    await tester.tap(find.descendant(of: cards, matching: find.byTooltip('Fold homelab')));
    await tester.pump();
    expect(find.descendant(of: cards, matching: find.text('conveyor')), findsNothing, reason: 'gone on the first frame');
    await tester.tap(find.descendant(of: cards, matching: find.byTooltip('Unfold homelab')));
    await tester.pump();
    expect(find.descendant(of: cards, matching: find.text('conveyor')), findsOneWidget, reason: 'back on the first frame');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
