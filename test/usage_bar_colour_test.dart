import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/clock.dart' show debugClock;
import 'package:pocket_rig/data/usage_rings.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/theme.dart';
import 'package:pocket_rig/ui/usage_strip.dart';

final now = DateTime.utc(2026, 11, 2, 12);
final a = Host(id: 'a', name: 'a', address: '10.0.0.1', sshUser: 'u');

HostUsage usage(num weekly, num five, {Duration age = Duration.zero}) => HostUsage(host: 'local', provider: 'claude', windows: [
      UsageWindow(window: 'weekly', usedPercent: weekly, resetsAt: now.add(const Duration(days: 3)), asOf: now.subtract(age)),
      UsageWindow(window: 'five_hour', usedPercent: five, resetsAt: now.add(const Duration(hours: 1)), asOf: now.subtract(age)),
    ]);

/// The fill of each bar painter under [of], in order.
List<Color> fills(WidgetTester tester, Finder of) => [
      for (final c in tester.widgetList<CustomPaint>(find.descendant(of: of, matching: find.byType(CustomPaint))))
        if (c.painter.runtimeType.toString() == '_BarPainter') (c.painter as dynamic).fill as Color,
    ];

void main() {
  setUp(() {
    usageNow.reset();
    debugClock = now;
  });
  tearDown(() => debugClock = null);
  const k = Tokens.light;
  Future<void> pump(WidgetTester tester, Widget w) =>
      tester.pumpWidget(MaterialApp(theme: buildTheme(k, Brightness.light), home: Scaffold(body: w)));

  testWidgets('a host bar fill is the used colour too (60/80), not the pace', (tester) async {
    usageNow.set([(a, [usage(43, 80)])]); // exactly on pace, but at 80: red all the same
    await pump(tester, HostUsageBar(host: a, window: HostUsageBar.fiveHour, now: now));
    expect(fills(tester, find.byType(HostUsageBar)), [k.removed]);
    usageNow.set([(a, [usage(43, 65)])]);
    await pump(tester, HostUsageBar(host: a, window: HostUsageBar.fiveHour, now: now));
    expect(fills(tester, find.byType(HostUsageBar)), [k.waitDot], reason: '60-79 is amber');
  });
}
