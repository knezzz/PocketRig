import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart' show fleet;
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/reminders_card.dart';

void main() {
  test('how often, in words', () {
    expect(reminderEvery(86400), 'every day');
    expect(reminderEvery(259200), 'every 3 days');
    expect(reminderEvery(43200), 'every 12 h');
    expect(reminderEvery(900), 'every 15 min');
  });

  test('next fire is an interval after the later of last look and last fire; shown in local time', () {
    final j = WatchdogJob.fromJson({
      'jobId': 'x',
      'policy': 'periodic-reminder',
      'targetSession': 'lead@t',
      'intervalSeconds': 3600,
      'state': 'active',
      'lastEvaluationAt': '2026-12-22T06:00:00.000Z',
      'lastFireAt': '2026-12-22T06:30:00.000Z',
      'registeredBySession': 'openrig-studio',
      'specYaml': 'policy: periodic-reminder\nmessage: "hello"\n',
    });
    expect(j.nextFire, DateTime.utc(2026, 12, 22, 7, 30));
    expect(j.message, 'hello');
    expect(reminderSetBy(j.registeredBy), 'OpenRig Studio');
    expect(reminderSetBy('lead@team'), 'lead');
    final now = DateTime(2026, 12, 22, 8);
    expect(reminderWhen(DateTime(2026, 12, 22, 14, 30), now), '14:30');
    expect(reminderWhen(DateTime(2026, 12, 23, 8), now), 'tomorrow 08:00');
    expect(reminderWhen(DateTime(2026, 12, 25, 8), now), 'Dec 25 08:00');
    expect(reminderWhen(DateTime(2026, 12, 22, 7), now), 'due now');
    expect(reminderNext(DateTime(2026, 12, 23, 8), now), 'tomorrow 08:00');
    expect(reminderNext(DateTime(2026, 12, 22, 14, 30), now), 'next 14:30');
  });

  testWidgets('no reminders: the section is not there at all', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: RemindersCard(hosts: const [], fleet: fleet))));
    expect(find.textContaining('Reminders'), findsNothing);
    expect(tester.getSize(find.byType(RemindersCard)), Size.zero);
  });
}
