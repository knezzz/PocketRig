import 'dart:convert';
import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/usage_rings.dart' show UsageReading;
import 'package:pocket_rig/ui/theme.dart';
import 'package:pocket_rig/ui/usage_strip.dart';

void main() {
  test('pace colour: the shared cases', () {
    final cases = (jsonDecode(File('test/fixtures/pace_colour.json').readAsStringSync())['cases'] as List).cast<Map>();
    for (final c in cases) {
      final (from, to, t) = paceStops(c['ahead'] as int);
      expect((from, to), (c['from'], c['to']), reason: 'ahead ${c['ahead']}');
      expect(t, closeTo((c['t'] as num).toDouble(), 1e-9), reason: 'ahead ${c['ahead']}');
    }
  });

  test('an account window takes its pace colour, is always red from 80, and faint when old', () {
    final now = DateTime.utc(2026, 12, 8, 12);
    // A 5-hour window 90% through, so both 40 and 85 used are under pace.
    UsageReading w(int used, {Duration age = Duration.zero}) => UsageReading(
        window: 'five_hour', windowSeconds: 18000, usedPercent: used, resetsAt: now.add(const Duration(minutes: 30)), asOf: now.subtract(age));
    const k = Tokens.light;
    expect(usageColor(w(40), now, k), k.added);
    expect(usageColor(w(80), now, k), k.removed);
    expect(usageColor(w(85, age: const Duration(hours: 2)), now, k), k.faint);
  });

  test('pace colour: green at or under -5, gray on pace, red at or over +5, on both themes', () {
    for (final k in [Tokens.light, Tokens.dark]) {
      expect(paceColor(-20, k), k.added);
      expect(paceColor(-5, k), k.added);
      expect(paceColor(0, k), k.muted);
      expect(paceColor(5, k), k.removed);
      expect(paceColor(40, k), k.removed);
      expect(paceColor(3, k), Color.lerp(k.muted, k.removed, 3 / 5));
    }
  });
}
