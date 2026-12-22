import 'package:flutter/material.dart';
import 'package:flutter/widgets.dart' show debugOnRebuildDirtyWidget;
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart' show fleet;
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/ui/agent_panels.dart';
import 'package:pocket_rig/ui/chat_screen.dart';

import 'golden/fixtures.dart';

/// What a Mac chat rebuilds for one event: pinned so a notifier high in the tree cannot start rebuilding the whole conversation.
void main() {
  Future<Map<String, int>> rebuilt(WidgetTester tester, Future<void> Function() event) async {
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = await installFakes();
    agentPanelsNarrow.value = false;
    await tester.pumpWidget(MaterialApp(
        home: phone(store, ChatScreen(rigName: 'conveyor', seat: seatFromFixture('r-conveyor', 'lead'), asChat: true), width: 1440, height: 900)));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 250));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    }
    final counts = <String, int>{};
    debugOnRebuildDirtyWidget = (e, _) => counts[e.widget.runtimeType.toString()] = (counts[e.widget.runtimeType.toString()] ?? 0) + 1;
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    await event();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 250));
    debugOnRebuildDirtyWidget = null;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
    return counts;
  }

  testWidgets('the Info button rebuilds the dock and its header button, not the conversation', (tester) async {
    final c = await rebuilt(tester, () async => tester.tap(find.byTooltip('Info')));
    expect(c['ChatScreen'], isNull, reason: 'the screen itself is not rebuilt');
    expect(c.values.fold(0, (a, b) => a + b), lessThan(600), reason: 'measured 201');
  });

  testWidgets('a feed refresh rebuilds what shows the feed, not the conversation or the screen', (tester) async {
    final c = await rebuilt(tester, () async => tester.runAsync(() => fleet.feedFor(homelab).refresh()));
    expect(c['ChatScreen'], isNull);
    expect(c.values.fold(0, (a, b) => a + b), lessThan(600), reason: 'measured 182');
  });
}
