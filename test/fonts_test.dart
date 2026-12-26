import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/steady_text.dart';
import 'package:pocket_rig/ui/theme.dart';

void main() {
  test('Inter is the reading font, JetBrains Mono stays for code, and both are bundled with their licence', () {
    for (final w in ['400', '500', '600', '700']) {
      expect(File('assets/fonts/Inter-$w.ttf').existsSync(), isTrue, reason: 'Inter $w');
    }
    expect(File('assets/fonts/OFL-Inter.txt').readAsStringSync(), contains('SIL Open Font License'));
    expect(File('pubspec.yaml').readAsStringSync(), contains('family: Inter'));
    final t = buildTheme(Tokens.light, Brightness.light);
    expect(t.textTheme.bodyMedium?.fontFamily, fontText);
    expect(t.textTheme.bodyMedium?.fontFamilyFallback, contains(fontMono), reason: 'symbols Inter lacks fall back to the mono font');
  });

  testWidgets('mono() is still JetBrains Mono: paths, ids and commands keep their font', (tester) async {
    late TextStyle s;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
      s = mono(c);
      return const SizedBox();
    })));
    expect(s.fontFamily, fontMono);
  });

  testWidgets('SteadyText keeps its width when it turns bold (a selected tab must not push the next one)', (tester) async {
  Future<double> width(bool bold) async {
    await tester.pumpWidget(MaterialApp(home: Center(child: SteadyText('Progress tab', bold: bold, style: const TextStyle(fontFamily: fontText, fontSize: 14)))));
    return tester.getSize(find.byType(SteadyText)).width;
  }

  expect(await width(true), await width(false));
});
}
