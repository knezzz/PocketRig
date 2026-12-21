import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'desktop_test.dart' show pumpDesktop;
import 'golden/fixtures.dart';

void main() {
  testWidgets('a sidebar row with a model shows it, and its hover ⋯ (over the row\'s end) can be clicked', (tester) async {
    final store = await installFakes();
    await pumpDesktop(tester, store);
    for (var i = 0; i < 5 && find.text('app').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final sidebar = find.byKey(const ValueKey('sidebar'));
    expect(find.descendant(of: sidebar, matching: find.text('gpt-5')), findsWidgets, reason: 'impl runs gpt-5: the model is on its row');
    // The ⋯ shows on hover: the pointer goes onto the row, then onto the ⋯ itself, and clicks it.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.descendant(of: sidebar, matching: find.text('impl')).first));
    await tester.pump(const Duration(milliseconds: 200));
    await mouse.moveTo(tester.getCenter(find.byTooltip('Actions for impl').first));
    await tester.pump(const Duration(milliseconds: 200));
    await mouse.down(tester.getCenter(find.byTooltip('Actions for impl').first));
    await mouse.up();
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(find.widgetWithText(MenuItemButton, 'Agent details'), findsOneWidget, reason: 'the tap reached the ⋯ and opened the list');
  });
}
