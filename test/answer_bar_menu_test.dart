import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/ui/answer_bar.dart';

/// The ⋯ menu of an answer row belongs to the ask it was opened on: 'Allow & switch to auto' can never answer another one.
void main() {
  var auto = 0, allow = 0;
  Widget bar(Object? key) => MaterialApp(
      home: Scaffold(
          body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                  width: 400,
                  child: AnswerBar(askKey: key, onAllow: () => allow++, onDeny: () {}, onAllowAuto: () => auto++, extras: const [('Terminal', null)])))));

  for (final desktop in [false, true]) {
    testWidgets('${desktop ? 'Mac menu' : 'phone sheet'}: the ask changes while the ⋯ is open: the menu goes and nothing is answered',
        (tester) async {
      isDesktop = desktop;
      addTearDown(() => isDesktop = false);
      auto = allow = 0;
      await tester.pumpWidget(bar('ask 1'));
      await tester.tap(find.byTooltip('More ways to answer'));
      await tester.pumpAndSettle();
      expect(find.text('Allow & switch to auto'), findsOneWidget);
      await tester.pumpWidget(bar('ask 2'));
      await tester.pumpAndSettle();
      expect(find.text('Allow & switch to auto'), findsNothing, reason: 'closed with its ask');
      expect([auto, allow], [0, 0], reason: 'nothing was answered');
    });

    testWidgets('${desktop ? 'Mac menu' : 'phone sheet'}: the same ask rebuilt keeps its menu, and a pick answers it', (tester) async {
      isDesktop = desktop;
      addTearDown(() => isDesktop = false);
      auto = allow = 0;
      await tester.pumpWidget(bar('ask 1'));
      await tester.tap(find.byTooltip('More ways to answer'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(bar('ask 1'));
      await tester.pumpAndSettle();
      expect(find.text('Allow & switch to auto'), findsOneWidget);
      await tester.tap(find.text('Allow & switch to auto'));
      await tester.pumpAndSettle();
      expect(auto, 1);
    });
  }

  testWidgets('the card going away closes its menu', (tester) async {
    isDesktop = false;
    auto = 0;
    await tester.pumpWidget(bar('ask 1'));
    await tester.tap(find.byTooltip('More ways to answer'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
    await tester.pumpAndSettle();
    expect(find.text('Allow & switch to auto'), findsNothing);
    expect(auto, 0);
  });
}
