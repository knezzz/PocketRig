import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/accounts.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/data/usage_rings.dart';
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/ui/desktop_shell.dart' show AppShell;
import 'package:pocket_rig/ui/progress_bar.dart' show ProgressBar;
import 'package:pocket_rig/ui/theme.dart';
import 'package:pocket_rig/ui/usage_strip.dart';

import 'golden/fixtures.dart';

void main() {
  final now = DateTime.utc(2026, 11, 2, 12);
  AccountReading account({String provider = 'claude', String? email, Duration age = Duration.zero}) => AccountReading(provider: provider, email: email, windows: [
        UsageReading(window: 'five_hour', windowSeconds: 18000, usedPercent: 20, resetsAt: now.add(const Duration(hours: 1, minutes: 10)), asOf: now.subtract(age)),
        UsageReading(window: 'weekly', windowSeconds: 604800, usedPercent: 90, resetsAt: now.add(const Duration(days: 3, hours: 4)), asOf: now.subtract(age)),
      ]);

  testWidgets('each account is its name and one compact display-only line, grey under 60, amber 60-79, red from 80; a stale reading '
      'is faint; no reading, nothing', (tester) async {
    final store = await installFakes();
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    debugUsageClock = now;
    addTearDown(() {
      debugUsageClock = null;
      accountsNow.reset();
    });
    tester.view.physicalSize = const Size(1280, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppScope(store: store, child: MaterialApp(home: AppShell(key: UniqueKey()))));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    Future<void> show(Map<String, List<AccountReading>> v) async {
      accountsNow.value = v;
      await tester.pump();
    }

    await show({homelab.id: [account()]});
    const k = Tokens.light;
    final sidebar = find.byKey(const ValueKey('sidebar'));
    Finder inSide(String t) => find.descendant(of: sidebar, matching: find.text(t));
    Color colorOf(String text) => tester.widget<Text>(inSide(text)).style!.color!;
    expect(inSide('Claude'), findsOneWidget, reason: 'no account name: the provider alone');
    expect(inSide('5h'), findsOneWidget);
    expect(inSide('wk'), findsOneWidget);
    expect(find.descendant(of: sidebar, matching: find.textContaining('resets in')), findsNothing, reason: 'the resets are in the tooltip');
    expect(colorOf('20%'), k.muted, reason: '5h: under 60');
    expect(colorOf('90%'), k.removed, reason: 'week: from 80');
    final line = find.descendant(of: sidebar, matching: find.byType(HostUsageLine));
    final bars = find.descendant(of: line, matching: find.byType(ProgressBar));
    expect(bars, findsNWidgets(2), reason: 'a bar for each window, before its percent');
    expect(bars.first, paints..rrect()..rrect(color: k.muted));
    // Each tick is where even use would be: 1h 10m of 5h left, and 3d 4h of 7d.
    final progress = [for (final b in tester.widgetList<ProgressBar>(bars)) b];
    expect(progress[0].tick, closeTo(1 - 70 / 300, 0.001), reason: '5h pace');
    expect(progress[1].tick, closeTo(1 - (3 * 24 + 4) / 168, 0.001), reason: 'week pace');
    expect(progress.every((b) => b.track == k.border), isTrue, reason: 'a visible hairline track');
    expect(tester.getSize(line).height, lessThanOrEqualTo(20), reason: 'one compact row');
    expect(tester.getSize(bars.first).width, greaterThanOrEqualTo(40), reason: 'bars fill the line');
    expect(tester.widget<Tooltip>(find.descendant(of: line, matching: find.byType(Tooltip))).message, '5h 20%, 57% under pace, resets in 1h 10m\nweek 90%, 35% ahead of pace, resets in 3d 4h');
    bool said(String l) => find.byWidgetPredicate((w) => w is Semantics && w.properties.label == l).evaluate().isNotEmpty;
    expect(said('Claude, Claude usage, 5h 20%, 57% under pace, resets in 1h 10m, week 90%, 35% ahead of pace, resets in 3d 4h'), isTrue);

    await show({homelab.id: [account(age: const Duration(hours: 2)), account(provider: 'codex', email: 'sam@example.com')]});
    expect(inSide('5h'), findsNWidgets(2), reason: 'one per account, Codex too');
    expect(tester.widget<Text>(inSide('90%').first).style!.color, k.faint, reason: 'stale');
    expect(said('sam@example.com, Codex usage, 5h 20%, 57% under pace, resets in 1h 10m, week 90%, 35% ahead of pace, resets in 3d 4h'), isTrue);

    await show(const {});
    expect(inSide('5h'), findsNothing, reason: 'no reading, no line');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
