import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/needs_you.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/kit.dart' show NavRow, navFillInset, navSideInset, NeedsBadge;
import 'package:pocket_rig/ui/theme.dart';

/// A rig of one waiting seat with [raw] session status; [rigStatus] is the daemon's rollup.
RigWithSeats _rig(String name, String rigStatus, String raw, {bool stopFlag = false, String? lifecycle}) => RigWithSeats(
      Rig(id: name, name: name, nodeCount: 1, runningCount: 0, attentionCount: 0, status: rigStatus),
      [
        Seat(
            rigId: name,
            logicalId: 'core.lead',
            sessionName: 'lead@$name',
            runtime: 'claude-code',
            needsInput: true,
            rawSessionStatus: raw,
            lifecycleState: lifecycle,
            intentionallyStopped: stopFlag),
      ],
    );

AttentionItem _ask(String asker) => AttentionItem(id: asker, kind: 'action', summary: 'Approve?', asker: asker);

List<String?> _who(List<RigWithSeats> rigs, List<String> askers) => [
      for (final i in needsYouList(rigs, const [], [for (final a in askers) _ask(a)])) i.seat?.sessionName ?? i.action?.asker
    ];

void main() {
  test('an ask stays whatever became of the seat that sent it: it still needs an answer (exited, deleted, running)', () {
    final rigs = [_rig('exited', 'stopped', 'exited'), _rig('old', 'stopped', 'superseded'), _rig('live', 'running', 'running')];
    expect(_who(rigs, ['lead@exited', 'lead@old', 'lead@live', 'lead@gone']), ['lead@live', 'lead@exited', 'lead@old', 'lead@live', 'lead@gone'],
        reason: 'the live waiting seat first, then every ask');
  });

  test('an open update to the person is not in the needs-you list (an FYI), it has its own', () {
    final update = AttentionItem(id: 'queue-update:u1', kind: 'update', summary: 'FYI', asker: 'lead@live');
    expect(needsYouList(const [], const [], [update]), isEmpty);
    expect([for (final i in updatesList(const [], [update])) i.action?.id], ['queue-update:u1']);
  });

  test('an exited seat is stopped, not waiting, though the daemon kept its flag; a rig with no status is unknown', () {
    final s = _rig('shut', 'stopped', 'exited').seats.single;
    expect(s.daemonAsks, isTrue);
    expect(s.needsInput, isFalse);
    expect(s.state, SeatState.stopped);
    expect(Rig.fromJson(const {'rigId': 'x', 'name': 'x'}).status, 'unknown');
  });

  testWidgets('the Inbox count ends at the row\'s right edge, not before an empty column', (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(300, 400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        home: const Scaffold(body: NavRow(leading: Icon(Icons.inbox_outlined, size: 16), label: 'Inbox', count: 3))));
    final right = tester.getTopRight(find.byType(NavRow)).dx;
    // Only the row's side padding and the fill's inset are to the count's right; the old empty column was 24 to 44 more.
    expect(right - tester.getTopRight(find.byType(NeedsBadge)).dx, navSideInset() + navFillInset);
  });
}
