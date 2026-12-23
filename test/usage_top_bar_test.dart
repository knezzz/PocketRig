import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/clock.dart' show debugClock;
import 'package:pocket_rig/data/usage_rings.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/theme.dart';
import 'package:pocket_rig/ui/usage_strip.dart';

final now = DateTime.utc(2026, 11, 2, 12);
final h = Host(id: 'h', name: 'h', address: '10.0.0.1', sshUser: 'u');

HostUsage reading({num five = 71, Duration fiveResets = const Duration(hours: 1)}) => HostUsage(host: 'local', provider: 'claude', windows: [
      UsageWindow(window: 'five_hour', usedPercent: five, resetsAt: now.add(fiveResets), asOf: now),
      UsageWindow(window: 'weekly', usedPercent: 40, resetsAt: now.add(const Duration(days: 3)), asOf: now),
    ]);

Future<void> pump(WidgetTester tester) => tester.pumpWidget(MaterialApp(
    theme: buildTheme(Tokens.light, Brightness.light),
    home: Scaffold(body: UsageTopBar(host: h, child: const SizedBox.expand(key: ValueKey('below'))))));

double fill(WidgetTester tester) {
  final f = find.descendant(of: find.byType(UsageTopBar), matching: find.byType(FractionallySizedBox));
  return f.evaluate().isEmpty ? 0 : tester.widget<FractionallySizedBox>(f).widthFactor!;
}

void main() {
  setUp(() {
    usageNow.reset();
    debugClock = now;
  });
  tearDown(() => debugClock = null);

  testWidgets('with a reading: a 3 px bar over the full width, filled to the 5-hour %, saying both windows', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    usageNow.set([(h, [reading()])]);
    await pump(tester);
    expect(fill(tester), closeTo(0.71, 1e-9));
    final track = find.descendant(of: find.byType(UsageTopBar), matching: find.byType(Tooltip));
    expect(tester.getSize(track).width, 800);
    expect(tester.getSize(track).height, 3);
    final tip = tester.widget<Tooltip>(track).message!;
    expect(tip, allOf(contains('5h 71%'), contains('week 40%'), contains('resets in')), reason: tip);
  });

  testWidgets('no reading: no bar and nothing moves; a reading that arrives later keeps the child mounted', (tester) async {
    await pump(tester);
    expect(find.byType(Tooltip), findsNothing);
    final below = tester.getTopLeft(find.byKey(const ValueKey('below')));
    final el = tester.element(find.byKey(const ValueKey('below')));
    usageNow.set([(h, [reading()])]);
    await tester.pump();
    expect(find.byType(Tooltip), findsOneWidget);
    expect(tester.element(find.byKey(const ValueKey('below'))), same(el), reason: 'not remounted');
    expect(tester.getTopLeft(find.byKey(const ValueKey('below'))).dy, below.dy + 3);
  });

  testWidgets('a 5-hour window that has reset since shows its empty track, never the old number', (tester) async {
    usageNow.set([(h, [reading(five: 83, fiveResets: const Duration(minutes: -5))])]);
    await pump(tester);
    expect(find.byType(Tooltip), findsOneWidget);
    expect(fill(tester), 0);
    expect(tester.widget<Tooltip>(find.byType(Tooltip)).message, contains('5h: no reading since reset'));
  });

  testWidgets('on a phone a long press in the top 24 px shows the tooltip, and a tap there still reaches a button under it', (tester) async {
    usageNow.set([(h, [reading()])]);
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        home: Scaffold(body: UsageTopBar(host: h, child: Align(alignment: Alignment.topLeft, child: SizedBox(width: 200, height: 40, child: TextButton(onPressed: () => taps++, child: const Text('back'))))))));
    final at = tester.getTopLeft(find.byType(UsageTopBar)) + const Offset(100, 12);
    await tester.tapAt(at);
    await tester.pump();
    expect(taps, 1, reason: 'a tap goes to the top bar\'s button');
    expect(find.textContaining('week 40%'), findsNothing);
    await tester.longPressAt(at);
    await tester.pump();
    expect(find.textContaining('week 40%'), findsWidgets, reason: 'the long press shows both windows');
  });

  testWidgets('only the week has a reading: no bar at all (no empty 5-hour track)', (tester) async {
    usageNow.set([(h, [HostUsage(host: 'local', provider: 'claude', windows: [UsageWindow(window: 'weekly', usedPercent: 40, resetsAt: now.add(const Duration(days: 3)), asOf: now)])])]);
    await pump(tester);
    expect(find.byType(Tooltip), findsNothing);
  });
}
