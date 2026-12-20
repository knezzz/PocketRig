import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/details_card.dart';
import 'package:pocket_rig/ui/theme.dart';

import 'golden/fixtures.dart';

void main() {
  testWidgets('the Details card Model row names the model first, then the permissions as its second line', (tester) async {
    final store = await installFakes();
    final seat = Seat.fromJson({
      'rigId': 'r1',
      'logicalId': 'lead',
      'canonicalSessionName': 'lead@team',
      'runtime': 'claude-code',
      'modelObservation': {'status': 'observed', 'model': 'claude-opus-5-5'},
      'effort': 'high',
      'permissionMode': 'auto',
    });
    await tester.pumpWidget(AppScope(
      store: store,
      child: MaterialApp(theme: buildTheme(Tokens.light, Brightness.light), home: Scaffold(body: DetailsCard(seat, mode: 'auto'))),
    ));
    await tester.pump();
    expect(find.text('Opus 5.5 · high'), findsOneWidget, reason: 'the model it last answered with, then its effort');
    final pm = PermissionMode.fromWire('auto')!;
    expect(find.text(pm.hint), findsOneWidget, reason: 'the permissions as the second line');
    expect(tester.getTopLeft(find.text('Opus 5.5 · high')).dy, lessThan(tester.getTopLeft(find.text(pm.hint)).dy));
  });
}
