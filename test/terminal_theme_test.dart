import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/terminal_style.dart';
import 'package:pocket_rig/ui/theme.dart';

double _ratio(double a, double b) => a > b ? (a + 0.05) / (b + 0.05) : (b + 0.05) / (a + 0.05);

void main() {
  test('terminal text colours reach 4.5:1 in both app themes', () {
    for (final k in [Tokens.light, Tokens.dark]) {
      final t = terminalTheme(k);
      expect(t.foreground, k.termFg);
      // Not black: programs use it as a background.
      for (final c in [
        t.foreground, t.red, t.green, t.yellow, t.blue, t.magenta, t.cyan, t.white, t.brightBlack, t.brightRed,
        t.brightGreen, t.brightYellow, t.brightBlue, t.brightMagenta, t.brightCyan, t.brightWhite,
      ]) {
        expect(_ratio(c.computeLuminance(), k.termBg.computeLuminance()), greaterThanOrEqualTo(4.5), reason: '$c');
      }
    }
  });
}
