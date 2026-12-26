import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/clock.dart' show debugClock;
import 'package:pocket_rig/data/usage_rings.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/theme.dart';
import 'package:pocket_rig/ui/usage_strip.dart';

Host host(String id) => Host(id: id, name: id, address: '10.0.0.1', sshUser: 'u');

HostUsage usage(String provider, num weekly, {String sub = 'local', num? five = 99, Duration age = Duration.zero}) {
  final now = DateTime.utc(2026, 11, 2, 12);
  final asOf = now.subtract(age);
  return HostUsage(host: sub, provider: provider, windows: [
    UsageWindow(window: 'weekly', usedPercent: weekly, resetsAt: now.add(const Duration(days: 3)), asOf: asOf),
    if (five != null)
      UsageWindow(window: 'five_hour', usedPercent: five, resetsAt: now.add(const Duration(hours: 1)), asOf: asOf),
  ]);
}

Future<void> pump(WidgetTester tester, Host h) => tester.pumpWidget(MaterialApp(
      theme: buildTheme(Tokens.light, Brightness.light),
      home: Scaffold(body: HostUsageBar(host: h, now: DateTime.utc(2026, 11, 2, 12))),
    ));

void main() {
  setUp(() {
    usageNow.reset();
    debugClock = DateTime.utc(2026, 11, 2, 12);
  });
  tearDown(() => debugClock = null);

  testWidgets('shows the highest weekly use for this host only', (tester) async {
    final a = host('a'), b = host('b');
    usageNow.set([
      (a, [usage('claude', 40), usage('codex', 62, sub: 'box')]),
      (b, [usage('claude', 90)]),
    ]);
    final semantics = tester.ensureSemantics();
    await pump(tester, a);
    expect(find.bySemanticsLabel('Codex 7-day usage 62%'), findsOneWidget);
    expect(tester.getSize(find.byType(HostUsageBar)).height, 4);
    semantics.dispose();
  });

  testWidgets('no weekly reading for the host draws nothing', (tester) async {
    usageNow.set([(host('b'), [usage('claude', 90)])]);
    await pump(tester, host('a'));
    expect(tester.getSize(find.byType(HostUsageBar)), Size.zero);
  });

  testWidgets('the 5-hour bar shows the highest 5-hour use and reads like the week bar', (tester) async {
    final a = host('a');
    usageNow.set([
      (a, [usage('claude', 10, five: 31), usage('codex', 20, sub: 'box', five: 58)]),
    ]);
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Tokens.light, Brightness.light),
      home: Scaffold(
          body: HostUsageBar(host: a, window: HostUsageBar.fiveHour, now: DateTime.utc(2026, 11, 2, 12))),
    ));
    expect(find.bySemanticsLabel('Codex 5-hour usage 58%'), findsOneWidget);
    expect(tester.getSize(find.byType(HostUsageBar)).height, 4);
    expect(HostUsageBar.labelsFor(a), ['Codex 5-hour usage 58%', 'Codex 7-day usage 20%']);
    semantics.dispose();
  });

  testWidgets('no 5-hour reading: the bar draws nothing alone, but as a row it keeps its space', (tester) async {
    final a = host('a');
    usageNow.set([(a, [usage('claude', 40, five: null)])]);
    Widget app(Widget w) => MaterialApp(theme: buildTheme(Tokens.light, Brightness.light), home: Scaffold(body: w));
    final clock = DateTime.utc(2026, 11, 2, 12);
    await tester.pumpWidget(app(HostUsageBar(host: a, window: HostUsageBar.fiveHour, now: clock)));
    expect(tester.getSize(find.byType(HostUsageBar)), Size.zero);
    await tester.pumpWidget(app(HostUsageBar(host: a, window: HostUsageBar.fiveHour, topGap: 3, asRow: true, now: clock)));
    expect(tester.getSize(find.byType(HostUsageBar)).height, 3 + HostUsageBar.rowHeight);
    expect(HostUsageBar.labelsFor(a), ['Claude 7-day usage 40%']);
  });

  testWidgets('a fresh reading beats a stale one, then the highest wins', (tester) async {
    final a = host('a');
    final clock = DateTime.utc(2026, 11, 2, 12);
    usageNow.set([
      (a, [usage('claude', 90, five: 90, age: const Duration(hours: 3)), usage('codex', 40, sub: 'box', five: 25)]),
    ]);
    expect(HostUsageBar.labelFor(a, HostUsageBar.weekly, clock), 'Codex 7-day usage 40%', reason: 'stale 90 vs fresh 40');
    expect(HostUsageBar.labelFor(a, HostUsageBar.fiveHour, clock), 'Codex 5-hour usage 25%');
    usageNow.set([
      (a, [usage('claude', 90, age: const Duration(hours: 3)), usage('codex', 40, sub: 'box', age: const Duration(hours: 2))]),
    ]);
    expect(HostUsageBar.labelFor(a, HostUsageBar.weekly, clock), 'Claude 7-day usage 90%', reason: 'all stale: highest');
  });
}
