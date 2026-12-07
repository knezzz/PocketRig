import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/needs_you.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/kit.dart' show NavRow, navFillInset, navSideInset;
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
  test('an ask hides only on positive evidence: the seat\'s session exited or was superseded', () {
    final rigs = [_rig('exited', 'stopped', 'exited'), _rig('old', 'stopped', 'superseded'), _rig('live', 'running', 'running')];
    expect(_who(rigs, ['lead@exited', 'lead@old', 'lead@live']), ['lead@live', 'lead@live']);
  });

  test('a detached seat that is waiting keeps its ask, and so does an all-detached rig (its rollup reads stopped)', () {
    final rigs = [_rig('boot', 'stopped', 'detached', lifecycle: 'detached')];
    expect(_who(rigs, ['lead@boot']), ['lead@boot', 'lead@boot']);
    expect(rigs.single.seats.single.state, SeatState.needsYou, reason: 'waiting wins over detached');
  });

  test('a seat with the intentional-stop flag that is still running keeps its ask', () {
    final rigs = [_rig('stopping', 'running', 'running', stopFlag: true)];
    expect(_who(rigs, ['lead@stopping']), ['lead@stopping', 'lead@stopping']);
  });

  test('a deleted rig\'s ask hides once the rig lists are loaded, and stays while they are not', () {
    final rigs = [_rig('live', 'running', 'running'), _rig('a@b', 'running', 'running')];
    List<String?> who(List<String> askers, {required bool loaded, List<RigWithSeats> archived = const []}) => [
          for (final i in needsYouList(rigs, const [], [for (final a in askers) _ask(a)], rigsLoaded: loaded, archived: archived))
            i.action?.asker
        ].whereType<String>().toList();
    expect(who(['lead@gone'], loaded: true), isEmpty, reason: 'deleted: in neither list');
    expect(who(['lead@gone'], loaded: false), ['lead@gone'], reason: 'the lists are not settled: nothing vanishes');
    expect(who(['lead@live'], loaded: true), ['lead@live'], reason: 'a listed running rig keeps its ask');
    expect(who(['lead', 'human@kernel', 'human-x@host'], loaded: true), hasLength(3), reason: 'not a rig\'s seat: stays');
    // A rig named with an '@': the name is after the FIRST one.
    expect(who(['lead@a@b'], loaded: true), ['lead@a@b'], reason: 'rig a@b is listed');
    expect(askerRig('lead@a@b'), 'a@b');
  });

  test('an archived rig: a live waiting seat keeps its ask, an exited seat\'s ask hides, an unread seat list keeps it', () {
    final rigs = [_rig('live', 'running', 'running')];
    final archived = [_rig('old', 'stopped', 'running'), _rig('dead', 'stopped', 'exited'), _rig('bare', 'stopped', 'running')];
    // 'bare' came back with no seats read.
    archived[2] = RigWithSeats(archived[2].rig, const []);
    final got = [
      for (final i in needsYouList(rigs, const [], [_ask('lead@old'), _ask('lead@dead'), _ask('lead@bare'), _ask('lead@gone')],
          rigsLoaded: true, archived: archived))
        i.action?.asker
    ].whereType<String>().toList();
    expect(got, ['lead@old', 'lead@bare'], reason: 'live and unread keep; exited and deleted hide');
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
    expect(right - tester.getTopRight(find.text('3')).dx, navSideInset() + navFillInset);
  });
}
