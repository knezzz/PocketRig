import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/clock.dart' show debugClock;
import 'package:pocket_rig/data/usage_rings.dart' show UsageReading;
import 'package:pocket_rig/ui/theme.dart';
import 'package:pocket_rig/ui/usage_strip.dart';

void main() {
  test('an account window is grey under 60, amber 60-79, red from 80 whatever its pace, and faint when old', () {
    final now = DateTime.utc(2026, 12, 8, 12);
    debugClock = now;
    addTearDown(() => debugClock = null);
    // A 5-hour window 90% through, so all of these are under pace; the colour must not care.
    UsageReading w(int used, {Duration age = Duration.zero}) => UsageReading(
        window: 'five_hour', windowSeconds: 18000, usedPercent: used, resetsAt: now.add(const Duration(minutes: 30)), asOf: now.subtract(age));
    for (final k in [Tokens.light, Tokens.dark]) {
      expect(usageColor(w(40), now, k), k.muted, reason: 'under pace is no longer green');
      expect(usageColor(w(59), now, k), k.muted);
      expect(usageColor(w(60), now, k), k.waitDot);
      expect(usageColor(w(79), now, k), k.waitDot);
      expect(usageColor(w(80), now, k), k.removed);
      expect(usageColor(w(85, age: const Duration(hours: 2)), now, k), k.faint);
    }
  });
}
