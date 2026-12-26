// Moving between a team's tabs changes only what is under the tab row: the header (its height, title, line and ⋯) and the tab row are the
// same widgets at the same place in every tab, at every window width, so the tabs stay under the pointer.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/ui/kit.dart' show PageHeader;
import 'package:pocket_rig/ui/rig_screen.dart' show RigScreen;
import 'package:pocket_rig/ui/tab_strip.dart' show TabStrip;
import 'package:pocket_rig/ui/theme.dart' show animateStatusSpinners;
import 'package:pocket_rig/ui/tiles_screen.dart' show TilesScreen;

import 'golden/fixtures.dart';

/// The header's size and the place of each of its parts.
Map<String, Rect> bar(WidgetTester t) {
  final head = find.byType(PageHeader).first;
  Rect of(Finder f, String what) {
    expect(f, findsOneWidget, reason: what);
    return t.getRect(f);
  }

  return {
    'bar': t.getRect(head),
    'title': t.getRect(find.descendant(of: head, matching: find.text('conveyor')).first),
    'tabs': of(find.byType(TabStrip<String>), 'tab row'),
    'more': of(find.byTooltip('Team options'), 'more'),
  };
}

void main() {
  setUp(() => animateStatusSpinners = false);

  for (final width in [1280.0, 700.0, 480.0]) {
    testWidgets('the header and the tab row are the same in every tab, at ${width.toInt()} wide', (tester) async {
      isDesktop = true;
      addTearDown(() => isDesktop = false);
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = await installFakes();
      await tester.pumpWidget(MaterialApp(home: phone(store, RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app'), width: width)));
      Future<void> settle() async {
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await settle();
      final first = bar(tester);
      for (final tab in ['Tiles', 'Graph', 'Work', 'Details']) {
        await tester.tap(find.descendant(of: find.byType(TabStrip<String>), matching: find.textContaining(tab)));
        await settle();
        if (tab == 'Tiles') expect(find.byType(TilesScreen), findsOneWidget);
        final now = bar(tester);
        for (final k in first.keys) {
          expect(now[k], first[k], reason: '$k is at the same place and size on $tab');
        }
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });
  }
}
