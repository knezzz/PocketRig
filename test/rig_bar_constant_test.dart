// Toggling Details | Tiles on the Mac changes only what is under the bar: the bar (its height, title, subline, switch, buttons and
// ⋯) is the same widget at the same place in both, at every window width, so the switch stays under the pointer.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/ui/kit.dart' show PageHeader;
import 'package:pocket_rig/ui/rig/rig_header.dart' show RigDetailsButton;
import 'package:pocket_rig/ui/rig/rig_host.dart' show RigHost, RigMode;
import 'package:pocket_rig/ui/rig/rig_subline.dart' show RigSubLine;
import 'package:pocket_rig/ui/rig_screen.dart' show RigScreen;
import 'package:pocket_rig/ui/tab_strip.dart' show TabStrip;
import 'package:pocket_rig/ui/theme.dart' show animateStatusSpinners;
import 'package:pocket_rig/ui/tiles_screen.dart' show TilesScreen;

import 'golden/fixtures.dart';

/// The bar's size and the place of each of its parts.
Map<String, Rect> bar(WidgetTester t) {
  final head = find.byType(PageHeader).first;
  Rect of(Finder f, String what) {
    expect(f, findsOneWidget, reason: what);
    return t.getRect(f);
  }

  return {
    'bar': t.getRect(head),
    'title': t.getRect(find.descendant(of: head, matching: find.textContaining('conveyor')).first),
    'subline': of(find.byType(RigSubLine), 'subline'),
    'details': of(find.byWidgetPredicate((w) => w is RigDetailsButton && w.label == 'Details'), 'details'),
    'tabs': of(find.byType(TabStrip<String>), 'tab row'),
    for (final (i, b) in find.descendant(of: head, matching: find.byType(ButtonStyleButton)).evaluate().indexed) 'button$i': t.getRect(find.byWidget(b.widget)),
    'more': of(find.byTooltip('Team options'), 'more'),
  };
}

void main() {
  setUp(() => animateStatusSpinners = false);

  for (final width in [1280.0, 700.0, 480.0]) {
    testWidgets('the Mac bar is the same on Details and Tiles, at ${width.toInt()} wide', (tester) async {
      isDesktop = true;
      addTearDown(() => isDesktop = false);
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = await installFakes();
      await tester.pumpWidget(MaterialApp(home: phone(store, RigHost(rig: rigFromFixture('r-conveyor'), projectName: 'app', initial: RigMode.rig), width: width)));
      Future<void> settle() async {
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await settle();
      expect(find.byType(RigScreen), findsOneWidget);
      final details = bar(tester);
      await tester.tap(find.byWidgetPredicate((w) => w is RigDetailsButton && w.label == 'Details'));
      await settle();
      expect(find.byType(TilesScreen), findsOneWidget);
      final tiles = bar(tester);
      expect(tiles.keys.toList(), details.keys.toList(), reason: 'the same parts');
      for (final k in details.keys) {
        expect(tiles[k], details[k], reason: '$k is at the same place and size');
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });
  }

  testWidgets('in Tiles no tab is selected; a tab opens Details on that tab, and Details starts on Agents again after Tiles', (tester) async {
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = await installFakes();
    await tester.pumpWidget(MaterialApp(home: phone(store, RigHost(rig: rigFromFixture('r-conveyor'), projectName: 'app'), width: 1280)));
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    expect(find.byType(TilesScreen), findsOneWidget);
    // The count is in the row from the start, so the tabs after Work are where they are on Details.
    expect(tester.widget<TabStrip<String>>(find.byType(TabStrip<String>)).labels, contains('Work 4'));
    final inTiles = {for (final t in ['Agents', 'Graph', 'Work 4', 'Code', 'Progress']) t: tester.getTopLeft(find.descendant(of: find.byType(TabStrip<String>), matching: find.text(t))).dx};
    expect(tester.widget<TabStrip<String>>(find.byType(TabStrip<String>)).selected, '', reason: 'no tab is selected in Tiles');
    expect([for (final l in tester.widget<TabStrip<String>>(find.byType(TabStrip<String>)).labels) l].take(2), ['Agents', 'Graph']);
    await tester.tap(find.descendant(of: find.byType(TabStrip<String>), matching: find.text('Code')));
    await settle();
    expect(find.byType(RigScreen), findsOneWidget, reason: 'a tab opens Details');
    expect(tester.widget<TabStrip<String>>(find.byType(TabStrip<String>)).selected, 'code', reason: 'on that tab');
    final onDetails = {for (final t in ['Agents', 'Graph', 'Work 4', 'Code', 'Progress']) t: tester.getTopLeft(find.descendant(of: find.byType(TabStrip<String>), matching: find.text(t))).dx};
    expect(onDetails, inTiles, reason: 'every tab is at the same x in Details and in Tiles');
    await tester.tap(find.byWidgetPredicate((w) => w is RigDetailsButton && w.label == 'Details'));
    await settle();
    expect(find.byType(TilesScreen), findsOneWidget);
    await tester.tap(find.byWidgetPredicate((w) => w is RigDetailsButton && w.label == 'Details'));
    await settle();
    expect(tester.widget<TabStrip<String>>(find.byType(TabStrip<String>)).selected, 'agents', reason: 'Details from the button starts on Agents');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
