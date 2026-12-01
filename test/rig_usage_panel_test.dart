import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart';
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/rig/overview_tab.dart';

import 'golden/fixtures.dart';

void main() {
  Widget body(HostStore store, List<Seat> seats) => AppScope(
        store: store,
        child: MaterialApp(
          home: Scaffold(
            body: RigBody(
              part: RigPart.seats,
              rig: Rig.fromJson({'rigId': 'r1', 'name': 'conveyor', 'status': 'running'}),
              seats: seats,
              queue: const [],
              events: const [],
              onRefresh: () async {},
              onOpenSeat: (_) {},
              onSeatMore: (_) {},
            ),
          ),
        ),
      );
  Seat seat({int? tokens}) => Seat(rigId: 'r1', logicalId: 'lead', runtime: 'claude-code', inputTokens: tokens, outputTokens: tokens == null ? null : 5);

  testWidgets('the rig Usage panel is hidden while the rig has used 0 tokens, and shows once it has', (tester) async {
    final store = await installFakes();
    tester.view.physicalSize = const Size(1280, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(body(store, [seat()]));
    await tester.pump();
    expect(find.text('Agents · 1'.toUpperCase()), findsOneWidget, reason: 'the page is there');
    expect(find.text('Usage'.toUpperCase()), findsNothing);
    expect(find.textContaining(' tokens'), findsNothing);
    await tester.pumpWidget(body(store, [seat(tokens: 1200)]));
    await tester.pump();
    expect(find.text('Usage'.toUpperCase()), findsOneWidget);
    expect(find.textContaining(' tokens'), findsOneWidget);
  });
}
