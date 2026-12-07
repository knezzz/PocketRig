import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/ui/chat_screen.dart';
import 'package:pocket_rig/ui/theme.dart' show kDialogWidth;

import 'golden/fixtures.dart';

/// The chat composer's model and effort pickers are pick sheets: the 520 centred dialog on the Mac, the sheet on a phone.
void main() {
  for (final (label, title) in [('Model', 'Model'), ('Effort', 'Effort')]) {
    for (final desktop in [true, false]) {
      testWidgets('$label picker: ${desktop ? 'a dialog on the Mac, dismissing it picks nothing' : 'a sheet on a phone'}', (tester) async {
        isDesktop = desktop;
        addTearDown(() => isDesktop = false);
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final handle = tester.ensureSemantics();
        final store = await installFakes();
        await tester.pumpWidget(MaterialApp(
            home: phone(store, ChatScreen(rigName: 'release-train', seat: seatFromFixture('r-release', 'docs'), asChat: true))));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.tap(find.bySemanticsLabel(RegExp('^$label: .*change')).first);
        await tester.pumpAndSettle();
        expect(find.text(title), findsWidgets);
        if (desktop) {
          expect(find.byType(Dialog), findsOneWidget);
          expect(find.byType(BottomSheet), findsNothing);
          expect(tester.getSize(find.descendant(of: find.byType(Dialog), matching: find.byType(Material)).first).width, kDialogWidth);
          await tester.tapAt(const Offset(5, 5));
          await tester.pumpAndSettle();
          expect(find.byType(Dialog), findsNothing, reason: 'dismissed: nothing was picked');
        } else {
          expect(find.byType(BottomSheet), findsOneWidget);
          expect(find.byType(Dialog), findsNothing);
        }
        handle.dispose();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 12));
      });
    }
  }
}
