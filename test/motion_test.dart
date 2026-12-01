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
    await tester.pump();
    await tester.pump(); // the clock starts two frames after an open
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

  Widget revealHost(bool open, bool reduce) => MediaQuery(
      data: MediaQueryData(disableAnimations: reduce),
      child: MaterialApp(home: Scaffold(body: Reveal(open: open, child: const SizedBox(height: 100, child: Text('body'))))));

  testWidgets('reduced motion: Reveal snaps open and shut on the first frame', (tester) async {
    await tester.pumpWidget(revealHost(false, true));
    expect(find.text('body'), findsNothing);
    await tester.pumpWidget(revealHost(true, true));
    expect(find.text('body'), findsOneWidget);
    expect(tester.getSize(find.byType(Reveal)).height, 100, reason: 'full size with no pump of time');
    await tester.pumpWidget(revealHost(false, true));
    expect(find.text('body'), findsNothing, reason: 'gone at once');
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('control: without reduced motion the same change is still part way after 50 ms', (tester) async {
    await tester.pumpWidget(revealHost(false, false));
    await tester.pumpWidget(revealHost(true, false));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.getSize(find.byType(Reveal)).height, inExclusiveRange(0, 100));
  });

  testWidgets('FadeOnChange fades its child in when the value changes, not at first build, and keeps its state', (tester) async {
    Widget host(int v) => MaterialApp(home: FadeOnChange(value: v, child: const _Counter()));
    double opacity() => tester.widget<FadeTransition>(find.descendant(of: find.byType(FadeOnChange), matching: find.byType(FadeTransition)).first).opacity.value;
    await tester.pumpWidget(host(0));
    expect(opacity(), 1);
    await tester.tap(find.byType(_Counter));
    await tester.pump();
    await tester.pumpWidget(host(1));
    await tester.pump(const Duration(milliseconds: 20));
    expect(opacity(), lessThan(1));
    await tester.pump(kMotionFlip);
    expect(opacity(), 1);
    expect(find.text('1'), findsOneWidget, reason: 'the child is not rebuilt from scratch');
  });
}

class _Counter extends StatefulWidget {
  const _Counter();
  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  var n = 0;
  @override
  Widget build(BuildContext context) => GestureDetector(onTap: () => setState(() => n++), child: Text('$n'));
}
