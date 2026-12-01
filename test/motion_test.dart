import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/reveal.dart';
import 'package:pocket_rig/ui/theme.dart';

void main() {
  Future<Duration> motion(WidgetTester tester, {required bool reduce, Duration? d}) async {
    late Duration got;
    await tester.pumpWidget(MediaQuery(
        data: MediaQueryData(disableAnimations: reduce),
        child: Builder(builder: (context) {
          got = d == null ? motionOf(context) : motionOf(context, d);
          return const SizedBox();
        })));
    return got;
  }

  testWidgets('motionOf is the app length, and zero when the system asks for no animation', (tester) async {
    expect(await motion(tester, reduce: false), kMotion);
    expect(await motion(tester, reduce: false, d: kMotionFlip), kMotionFlip);
    expect(await motion(tester, reduce: true), Duration.zero);
    expect(await motion(tester, reduce: true, d: kMotionFlip), Duration.zero);
  });

  testWidgets('Reveal grows and folds in kMotion, keeps its child while it folds, builds nothing closed', (tester) async {
    Widget host(bool open) => MaterialApp(home: Scaffold(body: Reveal(open: open, child: const SizedBox(height: 100, child: Text('body')))));
    await tester.pumpWidget(host(false));
    expect(find.text('body'), findsNothing);
    await tester.pumpWidget(host(true));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getSize(find.byType(Reveal)).height, inExclusiveRange(0, 100), reason: 'half way');
    await tester.pump(kMotion);
    expect(tester.getSize(find.byType(Reveal)).height, 100);
    await tester.pumpWidget(host(false));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('body'), findsOneWidget, reason: 'still there while it folds');
    await tester.pump(kMotion);
    expect(find.text('body'), findsNothing);
  });
}
