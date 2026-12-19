import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/agent_jobs.dart';
import 'package:pocket_rig/main.dart' show AppScope;
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/status_shape.dart' show StatusIcon;
import 'package:pocket_rig/ui/rig/seats_tab.dart';

import 'golden/fixtures.dart';

List<AgentJob> shells(int n) => AgentJob.parse([
      for (var i = 1; i <= n; i++)
        "J\t$i\tS\t0$i:00\t0\t0\t/bin/zsh -c source /h/.claude/shell-snapshots/s.sh && eval 'job $i' < /dev/null\n",
    ].join());

void main() {
  test('capShells: five shells list three and two more; exactly three list all three and no more', () {
    final five = capShells(shells(5));
    expect([for (final j in five.shown) j.short], ['job 1', 'job 2', 'job 3']);
    expect(five.more, 2);
    final three = capShells(shells(3));
    expect(three.shown, hasLength(3));
    expect(three.more, 0);
    expect(capShells(shells(0)).more, 0);
  });

  Future<void> pump(WidgetTester tester, Widget body) async {
    final store = await installFakes();
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppScope(store: store, child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: body)))));
    await tester.pump(const Duration(milliseconds: 300));
  }

  for (final (n, more) in [(5, 2), (3, 0)]) {
    testWidgets('the rig page list: $n shells list ${n - more}${more > 0 ? " and '+$more more'" : ' and no more row'}; each opens the full list', (tester) async {
      final lead = Seat(rigId: 'r', logicalId: 'lead', runtime: 'claude-code', resumeToken: 'sess-lead', activity: 'working')..jobs = shells(n);
      final opened = <String?>[];
      final seats = <String>[];
      await pump(tester, SeatList(seats: [lead], onOpen: (s) => seats.add(s.logicalId), onMore: (_) {}, onShells: (s, j) => opened.add(j?.short)));
      expect(find.textContaining('job 4', findRichText: true), findsNothing);
      expect(find.textContaining('+'), more > 0 ? findsOneWidget : findsNothing);
      expect(find.byType(StatusIcon), findsNWidgets(4), reason: 'the agent and three shells; the +N more row has no icon');
      for (var i = 1; i <= 3; i++) {
        await tester.tap(find.textContaining('job $i', findRichText: true));
      }
      if (more > 0) await tester.tap(find.text('+$more more'));
      expect(opened, ['job 1', 'job 2', 'job 3', if (more > 0) null]);
      expect(seats, isEmpty, reason: 'a shell opens the shells list, not the agent');
    });
  }

}
