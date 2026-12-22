import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/ui/desktop_shell.dart' show AppShell;
import 'package:pocket_rig/ui/progress_bar.dart' show ProgressBar;
import 'package:pocket_rig/ui/theme.dart';
import 'package:pocket_rig/ui/usage_strip.dart' show contextColor, contextWeight;

import 'golden/fixtures.dart';

void main() {
  test('context colour: grey under 60, amber 60-79, red from 80; the % bolder from 60', () {
    for (final k in [Tokens.light, Tokens.dark]) {
      expect(contextColor(0, k), k.muted);
      expect(contextColor(40, k), k.muted);
      expect(contextColor(59, k), k.muted);
      expect(contextColor(60, k), k.waitDot);
      expect(contextColor(79, k), k.waitDot);
      expect(contextColor(80, k), k.removed);
      expect(contextWeight(59), isNull);
      expect(contextWeight(60), FontWeight.w700, reason: 'the % is bolder from 60');
      expect(contextColor(100, k), k.removed);
    }
  });

  testWidgets('sidebar agent rows carry no context percent, bar or age (icon, name, status icon only); a row is 36dp', (tester) async {
    final store = await installFakes();
    store.sidebarWidth = 480;
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    showBarRigs = false;
    tester.view.physicalSize = const Size(1280, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppScope(store: store, child: MaterialApp(home: AppShell(key: UniqueKey()))));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final sidebar = find.descendant(of: find.byKey(const ValueKey('sidebar')), matching: find.byType(ListView));
    expect(find.descendant(of: sidebar, matching: find.text('84%')), findsNothing);
    expect(find.descendant(of: sidebar, matching: find.text('now')), findsNothing);
    final impl = find.ancestor(of: find.descendant(of: sidebar, matching: find.text('impl')).first, matching: find.byType(InkWell)).first;
    expect(find.descendant(of: impl, matching: find.byType(ProgressBar)), findsNothing);
    expect(tester.getSize(impl).height, 44, reason: 'an agent row is two lines: the name, the model');
  });
}
