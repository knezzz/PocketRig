import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/rig/seat_sheet.dart';

import 'golden/fixtures.dart';

void main() {
  testWidgets('the seat header\'s line under the name shows whole parts: the last go first, never "main ch…"', (tester) async {
    final store = await installFakes();
    final seat = Seat(rigId: 'r', logicalId: 'lead', sessionName: 'lead@r', runtime: 'claude-code', cwd: '/w/app');
    Future<void> show(double w) async {
      await tester.pumpWidget(AppScope(
          store: store,
          child: MaterialApp(home: Scaffold(body: Align(alignment: Alignment.topLeft, child: SizedBox(width: w, child: SeatHeader(rigName: 'conveyor', seat: seat)))))));
      await tester.pump();
    }

    await show(500);
    expect(find.textContaining('main checkout', findRichText: true), findsOneWidget);
    await show(180);
    expect(find.textContaining('main checkout', findRichText: true), findsNothing, reason: 'dropped whole, not cut');
    expect(find.textContaining('conveyor', findRichText: true), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
