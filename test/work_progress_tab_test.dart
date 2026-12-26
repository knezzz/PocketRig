import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/ui/rig/work_queue_screen.dart';
import 'package:pocket_rig/ui/theme.dart';

import 'golden/fixtures.dart';

void main() {
  testWidgets('Work has a third view, Progress: the mission checklist and the slices, in the same switch', (tester) async {
    final store = await installFakes();
    await tester.pumpWidget(AppScope(
      store: store,
      child: MaterialApp(theme: buildTheme(Tokens.light, Brightness.light), home: WorkScreen(rig: rigFromFixture('r-conveyor'))),
    ));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('Progress'), findsOneWidget, reason: 'the third choice of the Work switch');
    expect(find.textContaining('Slices ·'), findsNothing);
    await tester.tap(find.text('Progress'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('Slices · 3'), findsOneWidget);
    expect(find.text('Design the backoff'), findsOneWidget, reason: 'the mission checklist');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
