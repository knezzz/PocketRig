import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/kit.dart';
import 'package:pocket_rig/ui/theme.dart';

void main() {
  testWidgets('a SectionLabel is sentence case, Inter and muted: no caps, no letter spacing', (tester) async {
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Tokens.light, Brightness.light), home: const Scaffold(body: SectionLabel('Agents · 4'))));
    final t = tester.widget<Text>(find.text('Agents · 4'));
    expect(t.style?.fontFamily, isNot(fontMono), reason: 'a label is reading text');
    expect(t.style?.color, Tokens.light.muted);
    expect(t.style?.letterSpacing, isNull);
  });
}
