import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/needs_you.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/kit.dart' show NavRow, navFillInset, navSideInset;
import 'package:pocket_rig/ui/theme.dart';

RigWithSeats _rig(String name, String status, {bool seatStopped = false}) => RigWithSeats(
      Rig(id: name, name: name, nodeCount: 1, runningCount: status == 'stopped' ? 0 : 1, attentionCount: 0, status: status),
      [
        Seat(
            rigId: name,
            logicalId: 'core.lead',
            sessionName: 'lead@$name',
            runtime: 'claude-code',
            needsInput: true,
            rawSessionStatus: seatStopped ? 'exited' : 'running',
            intentionallyStopped: status == 'stopped' || seatStopped),
      ],
    );

AttentionItem _ask(String asker) => AttentionItem(id: asker, kind: 'action', summary: 'Approve?', asker: asker);

void main() {
  test('a stopped rig or a stopped seat asks nothing: not listed, not counted', () {
    final rigs = [_rig('live', 'running'), _rig('shut', 'stopped'), _rig('mixed', 'partial', seatStopped: true)];
    final list = needsYouList(rigs, const [], [_ask('lead@live'), _ask('lead@shut'), _ask('lead@mixed')]);
    // The running rig's seat and its ask count; the stopped rig's seat and ask, and the stopped seat's ask, do not.
    expect(list.map((i) => i.seat?.sessionName ?? i.action?.asker), ['lead@live', 'lead@live']);
  });

  test('a rig the feed does not list keeps its ask (it opens that seat\'s terminal)', () {
    expect(needsYouList(const [], const [], [_ask('lead@gone')]), hasLength(1));
  });

  test('a stopped seat is stopped, not waiting, though the daemon kept its flag', () {
    final s = _rig('shut', 'stopped').seats.single;
    expect(s.daemonAsks, isTrue);
    expect(s.needsInput, isFalse);
    expect(s.state, SeatState.stopped);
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
    expect(right - tester.getTopRight(find.text('3')).dx, navSideInset() + navFillInset);
  });
}
