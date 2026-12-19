import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/agent_details.dart';
import 'package:pocket_rig/ui/progress_bar.dart' show ContextBar;

import 'golden/fixtures.dart';

void main() {
  testWidgets('seat details: the ask card says what it wants once; the Context in the Details card has its bar between label and words',
      (tester) async {
    final store = await installFakes();
    final lead = seatFromFixture('r-conveyor', 'lead'); // waits on a permission, 62% context
    await tester.pumpWidget(MaterialApp(
        home: phone(
            store,
            SeatDetailsScreen(details: AgentDetails(seat: lead, jobs: const []), rigName: 'conveyor', onJobs: () {}),
            root: true)));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.textContaining('lead wants to run'), findsOneWidget, reason: 'the card says what it wants');
    expect(find.textContaining('Run npm run test:integration?'), findsNothing, reason: 'Status does not say it again');
    // The state is the ask card's own (amber, 'wants to run'); the Details card has Context: label over its value, the bar between.
    final label = tester.getTopLeft(find.text('Context')), value = tester.getTopLeft(find.text('62% of the conversation window used'));
    expect(value.dy, greaterThan(label.dy), reason: 'the value is under its label');
    final bar = tester.getTopLeft(find.byType(ContextBar));
    expect(bar.dy, allOf(greaterThan(label.dy), lessThan(value.dy)), reason: 'the bar sits between them');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
