import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/chat/message_views.dart' show WorkingLine;
import 'package:pocket_rig/ui/theme.dart';

/// An AnimatedSwitcher's exit runs on the reverse curve: kEaseOut there plays as an ease-in (it barely moves at first). The exit
/// uses kEaseOut.flipped, so it decelerates: mostly gone a quarter of the way through.
void main() {
  testWidgets('the working line\'s old label leaves decelerating: well under half its opacity at a quarter of the exit', (tester) async {
    Widget host(String label) => MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light), home: Scaffold(body: WorkingLine(label)));
    await tester.pumpWidget(host('Reading'));
    await tester.pumpWidget(host('Editing'));
    await tester.pump();
    await tester.pump(kMotion ~/ 4);
    final fades = tester.widgetList<FadeTransition>(find.descendant(of: find.byType(WorkingLine), matching: find.byType(FadeTransition)));
    final opacities = [for (final f in fades) f.opacity.value]..sort();
    expect(opacities.first, lessThan(.5), reason: 'the leaving label is mostly gone at 1/4 of its exit: $opacities');
  });
}
