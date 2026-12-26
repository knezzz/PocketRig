import 'package:flutter/material.dart';
import 'package:pocket_rig/ui/kit.dart' show PageHeader;
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/rig_screen.dart';
import 'package:pocket_rig/ui/theme.dart';

import 'golden/fixtures.dart';

void main() {
  setUp(() => animateStatusSpinners = false);

  testWidgets('renaming a rig shows the new name and keeps the real one in the overline', (tester) async {
    final store = await installFakes();
    await tester.pumpWidget(MaterialApp(home: phone(store, RigScreen(rig: rigFromFixture('r-conveyor'), projectName: 'app'))));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    await tester.tap(find.byTooltip('Team options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename…'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Billing');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(store.active!.rigNames, {'conveyor': 'Billing'});
    // The title is the renamed label; the real name is on the Details tab.
    expect(find.descendant(of: find.byType(PageHeader), matching: find.text('Billing')), findsOneWidget);
    await tester.tap(find.descendant(of: find.byWidgetPredicate((w) => w.runtimeType.toString().startsWith('TabStrip<')), matching: find.text('Details')));
    await tester.pumpAndSettle();
    expect(find.text('Name in OpenRig'), findsOneWidget);
    expect(find.text('conveyor'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
