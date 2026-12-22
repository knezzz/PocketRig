import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/status_shape.dart' show statusInk;
import 'package:pocket_rig/api/openrig_client.dart' show OpenRigClient;
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/models.dart' show QueueItem, QueueTransition;
import 'package:pocket_rig/ui/rig/queue_board.dart';
import 'package:pocket_rig/ui/kit.dart' show Tone, toneOfStatus;
import 'package:pocket_rig/ui/status_shape.dart' show Status, StatusShape;
import 'package:pocket_rig/ui/theme.dart' show Tokens, buildTheme;

import 'golden/fixtures.dart';

final _now = DateTime.utc(2026, 12, 13, 22, 45);
String _ago(Duration d) => _now.subtract(d).toIso8601String();

QueueItem _q(String id, String state,
        {String from = 'lead@shop', String to = 'builder@shop', Duration age = const Duration(minutes: 12), Map<String, Object?> more = const {}}) =>
    QueueItem.fromJson({
      'qitemId': id,
      'summary': 'Task $id',
      'state': state,
      'sourceSession': from,
      'destinationSession': to,
      'tsCreated': _ago(age),
      'tsUpdated': _ago(age),
      ...more,
    });

const _person = 'human-sam@kernel';

void main() {
  group('the column from the daemon\'s state', () {
    test('pending is To do, in progress is In progress, blocked is Blocked', () {
      expect(boardColumn(_q('a', 'pending'), _now), BoardColumn.todo);
      expect(boardColumn(_q('a', 'in-progress'), _now), BoardColumn.inProgress);
      expect(boardColumn(_q('a', 'blocked'), _now), BoardColumn.blocked);
    });
    test('an open ask to a person is Blocked, whatever its state; it is for you (amber, with Answer, on top) only when your Needs you feed has it', () {
      const yours = {'a'};
      for (final s in ['pending', 'in-progress', 'blocked']) {
        expect(boardColumn(_q('a', s, to: _person), _now), BoardColumn.blocked, reason: s);
        expect(boardColumn(_q('a', s, to: _person), _now, yours), BoardColumn.blocked, reason: s);
        expect(forYou(_q('a', s, to: _person), yours), isTrue, reason: '$s, humanIntent null counts as an ask');
        expect(forYou(_q('a', s, to: _person), const {}), isFalse, reason: '$s, not in your feed: another person\'s');
      }
      final fyi = _q('a', 'pending', to: _person, more: {'humanIntent': 'update'});
      expect(forYou(fyi, yours), isFalse);
      expect(boardColumn(fyi, _now), BoardColumn.todo);
      expect(forYou(_q('a', 'pending', to: 'human@host', more: {'humanIntent': 'action'}), yours), isTrue);
      expect(forYou(_q('a', 'done', to: _person), yours), isFalse, reason: 'closed: not waiting');
      expect(forYou(_q('a', 'pending', to: 'impl@shop'), yours), isFalse, reason: 'a seat, not a person');
    });
    test('every closed state is Done today in the last 24 hours, and off the board after', () {
      for (final s in ['done', 'failed', 'canceled', 'denied', 'handed-off']) {
        expect(boardColumn(_q('a', s, age: const Duration(hours: 23)), _now), BoardColumn.done, reason: s);
        expect(boardColumn(_q('a', s, age: const Duration(hours: 25)), _now), isNull, reason: '$s, older');
      }
    });
  });

  group('the current-state line, for every state in the spec\'s table', () {
    StateLine line(QueueItem q, [List<QueueItem> others = const [], Set<String> yours = const {'a'}]) =>
        stateLine(q, {for (final o in [q, ...others]) o.id: o}, _now, yours);

    test('pending, not claimed: Not picked up, the age at the right', () {
      expect(line(_q('a', 'pending')), (text: 'Not picked up', tone: Status.idle, age: '12 min'));
    });
    test('in progress: the owner, for the time since it was claimed', () {
      final q = _q('a', 'in-progress', age: const Duration(hours: 2), more: {'claimedAt': _ago(const Duration(minutes: 41))});
      expect(line(q), (text: 'builder, for 41 min', tone: Status.working, age: ''));
    });
    test('blocked on another row: its summary, and the wake when one is due', () {
      final other = _q('b', 'in-progress', more: {'summary': 'Refund endpoint'});
      final q = _q('a', 'blocked', age: const Duration(hours: 1), more: {
        'blockedOn': 'b',
        'waiting': {'nextBackstop': {'dueAt': _now.add(const Duration(minutes: 20)).toIso8601String(), 'owner': 'reviewer@shop'}},
      });
      expect(line(q, [other]), (text: 'On Refund endpoint, wakes in 20 min', tone: Status.idle, age: '1 h'));
      final noWake = _q('a', 'blocked', more: {'blockedOn': 'b'});
      expect(line(noWake, [other]).text, 'On Refund endpoint');
      expect(line(_q('a', 'blocked', more: {'blockedOn': 'qitem-gone'})).text, 'On qitem-gone', reason: 'not in the list: its id');
    });
    test('blocked on your answer: the ask\'s summary', () {
      final ask = _q('b', 'pending', to: _person, more: {'summary': 'Ship 2.4 today or wait for the fix?'});
      expect(line(_q('a', 'blocked', more: {'blockedOn': 'b'}), [ask], const {}).text, 'Waiting on your answer');
      expect(line(_q('a', 'blocked', more: {'blockedOn': _person}), const [], const {}).text, 'Waiting on your answer');
      expect(line(_q('a', 'blocked', more: {'blockedOn': _person}), const [], const {}).tone, Status.idle, reason: 'amber only for a row in your own feed');
      expect(line(_q('a', 'blocked', more: {'blockedOn': _person})).tone, Status.needsYou, reason: 'in your feed (parked on you): amber');
      final onAsk = _q('a', 'blocked', more: {'blockedOn': 'b'});
      OpenRigClient.linkBlockers([onAsk, ask]); // done once where the queue is read
      expect(line(onAsk, [ask], const {}).tone, Status.idle, reason: 'the ask beside it is the amber card; this one is not in your feed');
      expect(rowStatus(onAsk, null), Status.idle);
    });
    test('blocked on a gate: the gate in words', () {
      expect(line(_q('a', 'blocked', more: {'blockedOn': 'external:ci-green'})).text, 'On an outside event');
      expect(line(_q('a', 'blocked', more: {'blockedOn': 'auth:gh-login'})).text, 'On a sign-in');
      expect(line(_q('a', 'blocked', more: {'blockedOn': 'fold:main'})).text, 'On a fold');
    });
    test('open, addressed to you: Waiting for you, amber, no age (Answer takes its place)', () {
      expect(line(_q('a', 'pending', to: _person)), (text: 'Waiting for you, 12 min', tone: Status.needsYou, age: ''));
      expect(line(_q('a', 'pending', to: 'human@kernel'), const [], const {}), (text: 'Waiting for human', tone: Status.idle, age: '12 min'),
          reason: 'an ask to another person: not in your feed');
    });
    test('done: Done, Answered, Handed to, Canceled, Denied (no actor: the list rows don\'t carry who closed it)', () {
      Duration h(int n) => Duration(hours: n);
      expect(line(_q('a', 'done', age: h(1), more: {'closureReason': 'no-follow-on'})), (text: 'Done', tone: Status.stopped, age: '1 h'));
      final answered = _q('a', 'done', to: _person, age: h(3), more: {
        'humanQuestions': [
          {'id': 'card', 'question': 'Which card?', 'options': [{'id': 'live', 'label': 'Use the live key'}, {'id': 'sandbox', 'label': 'Use the sandbox key'}]},
        ],
        'humanAnswers': {'card': 'sandbox'},
      });
      expect(line(answered).text, 'You chose Use the sandbox key');
      expect(line(_q('a', 'done', more: {'humanAnswers': {'x': 'y'}})).text, 'Answered', reason: 'an answer it can\'t name');
      expect(line(_q('a', 'handed-off', more: {'closureReason': 'handed_off_to', 'handedOffTo': 'tester@shop'})).text, 'Handed to tester');
      expect(line(_q('a', 'done', more: {'closureReason': 'canceled'})).text, 'Canceled');
      expect(line(_q('a', 'canceled')).text, 'Canceled');
      expect(line(_q('a', 'done', more: {'closureReason': 'denied'})).text, 'Denied');
      expect(line(_q('a', 'denied')).text, 'Denied');
    });
    test("each closed word is written in its status colour: Done and Answered ok, Handed to idle, Canceled stopped, Denied failed", () {
      expect(line(_q('a', 'done', more: {'closureReason': 'no-follow-on'})).tone, Status.stopped);
      expect(line(_q('a', 'done', more: {'humanAnswers': {'x': 'y'}})).tone, Status.stopped);
      expect(line(_q('a', 'handed-off', more: {'closureReason': 'handed_off_to', 'handedOffTo': 'tester@shop'})).tone, Status.idle);
      expect(line(_q('a', 'canceled')).tone, Status.stopped);
      expect(line(_q('a', 'denied')).tone, Status.failed);
    });
    test('failed: Failed and the reason, in red', () {
      final q = _q('a', 'failed', age: const Duration(hours: 5), more: {'resolution': 'tests timed out\nmore detail'});
      expect(line(q), (text: 'Failed: tests timed out', tone: Status.failed, age: '5 h'));
      expect(line(_q('a', 'failed')).text, 'Failed');
    });
  });

  test('chips and who: the slice shortened to its prefix and last two parts, the mission when there is no slice', () {
    expect(missionChip(_q('a', 'pending', more: {'tags': ['mission:OPR.99.0.5', 'slice:OPR.99.0.5.3']})), (short: 'OPR.5.3', full: 'OPR.99.0.5.3'));
    expect(missionChip(_q('a', 'pending', more: {'tags': ['mission:OPR.5']})), (short: 'OPR.5', full: 'OPR.5'));
    expect(missionChip(_q('a', 'pending')), isNull);
    expect(fromTo(_q('a', 'pending')), 'lead to builder');
    expect(fromTo(_q('a', 'pending', to: _person), {'a'}), 'lead to you');
    expect(fromTo(_q('a', 'pending', to: _person)), 'lead to human-sam', reason: 'not yours to answer');
    expect(fromTo(_q('a', 'blocked', from: 'lead@shop', to: 'lead@shop')), 'lead');
  });

  group('the board', () {
    Future<void> pump(WidgetTester tester, List<QueueItem> items,
        {Size size = const Size(1280, 800), void Function(QueueItem)? onAnswer, void Function(QueueItem)? onOpen, Set<String> yours = const {'ask', 'b'}}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Tokens.dark, Brightness.dark),
        home: Scaffold(
          body: QueueBoard(items: items, now: _now, yours: yours, onOpen: onOpen ?? (_) {}, onAnswer: onAnswer ?? (_) {}, onOlder: () {}),
        ),
      ));
      await tester.pump();
    }

    testWidgets('an 800 wide pane never scrolls the columns sideways: the four are tabs below boardColumnsFrom, side by side from it', (tester) async {
      isDesktop = true;
      addTearDown(() => isDesktop = false);
      await pump(tester, [_q('a', 'pending', more: {'summary': 'Ship it'})], size: const Size(800, 800));
      expect(find.byWidgetPredicate((w) => w is SingleChildScrollView && w.scrollDirection == Axis.horizontal), findsNothing);
      await pump(tester, [_q('a', 'pending', more: {'summary': 'Ship it'})], size: const Size(boardColumnsFrom, 800));
      expect(find.byWidgetPredicate((w) => w is SingleChildScrollView && w.scrollDirection == Axis.horizontal), findsNothing);
      expect(find.text('Done today'), findsOneWidget);
      expect(tester.getRect(find.text('Done today')).right, lessThanOrEqualTo(boardColumnsFrom), reason: 'the last column is on screen');
    });

    testWidgets('an ask to another person: in Waiting as "Waiting for <person>", no amber, no Answer', (tester) async {
      isDesktop = true;
      addTearDown(() => isDesktop = false);
      await pump(tester, [_q('kern', 'pending', to: 'human@kernel', more: {'summary': 'Ship 2.4 today?'})]);
      final card = find.widgetWithText(QueueCard, 'Ship 2.4 today?');
      expect(find.descendant(of: card, matching: find.text('Waiting for human')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('Answer')), findsNothing);
      final shape = tester.widget<Material>(find.descendant(of: card, matching: find.byType(Material)).first).shape as RoundedRectangleBorder;
      expect(shape.side.color, Tokens.dark.border);
    });

    testWidgets("a row blocked on the person ('On your answer') is an amber card with the amber triangle, like Waiting for you, and has no Answer button; one blocked on an outside wait is grey", (tester) async {
      isDesktop = true;
      addTearDown(() => isDesktop = false);
      await pump(tester, [
        _q('onme', 'blocked', age: const Duration(minutes: 5), more: {'summary': 'Ship 2.4 today?', 'blockedOn': _person}),
        _q('wait', 'blocked', age: const Duration(minutes: 5), more: {'summary': 'Release 2.4', 'blockedOn': 'external:ci'}),
      ]);
      final onMe = find.widgetWithText(QueueCard, 'Ship 2.4 today?'), waiting = find.widgetWithText(QueueCard, 'Release 2.4');
      RoundedRectangleBorder shapeOf(Finder f) => tester.widget<Material>(find.descendant(of: f, matching: find.byType(Material)).first).shape as RoundedRectangleBorder;
      expect(shapeOf(onMe).side.color, Tokens.dark.border, reason: 'parked on a person who is not in your feed: neutral, so every amber card has Answer');
      expect(find.descendant(of: onMe, matching: find.text('Answer')), findsNothing);
      expect(shapeOf(waiting).side.color, Tokens.dark.border);
      expect(find.descendant(of: waiting, matching: find.byWidgetPredicate((w) => w is StatusShape && w.status == Status.idle)), findsOneWidget);
    });

    testWidgets('a card for you: the amber border, the triangle, Answer; its place does not change; spoken label', (tester) async {
      isDesktop = true;
      addTearDown(() => isDesktop = false);
      final handle = tester.ensureSemantics();
      final answered = <String>[];
      await pump(tester, [
        _q('blk', 'blocked', age: const Duration(minutes: 1), more: {'summary': 'Release 2.4', 'blockedOn': 'external:ci'}),
        _q('ask', 'pending', to: _person, age: const Duration(minutes: 12), more: {'summary': 'Ship 2.4 today?'}),
      ], onAnswer: (q) => answered.add(q.id));
      final ask = find.widgetWithText(QueueCard, 'Ship 2.4 today?');
      final blk = find.widgetWithText(QueueCard, 'Release 2.4');
      expect(tester.getTopLeft(ask).dx, tester.getTopLeft(blk).dx, reason: 'an ask for you is in the Blocked column');
      expect(tester.getTopLeft(ask).dy, lessThan(tester.getTopLeft(blk).dy), reason: 'and on top of it, though the other row is newer');
      final shape = tester.widget<Material>(find.descendant(of: ask, matching: find.byType(Material)).first).shape as RoundedRectangleBorder;
      expect(shape.side.color, Tokens.dark.waitLine);
      final other = tester.widget<Material>(find.descendant(of: blk, matching: find.byType(Material)).first).shape as RoundedRectangleBorder;
      expect(other.side.color, Tokens.dark.border, reason: 'a card waiting on an outside wait is plain grey: not amber (for you), not red (broken)');
      expect(other.side.color, isNot(Tokens.dark.waitLine));
      expect(find.bySemanticsLabel('Ship 2.4 today?, Blocked, Waiting for you, 12 min'), findsOneWidget);
      expect(find.bySemanticsLabel('Release 2.4, Blocked, On an outside event, 1 min'), findsOneWidget);
      await tester.tap(find.descendant(of: ask, matching: find.text('Answer')));
      expect(answered, ['ask']);
      handle.dispose();
    });

    testWidgets('an empty column keeps its header and count, and says so; chips: Urgent, Critical, never Routine', (tester) async {
      isDesktop = true;
      addTearDown(() => isDesktop = false);
      await pump(tester, [
        _q('u', 'pending', more: {'priority': 'urgent'}),
        _q('c', 'blocked', more: {'priority': 'critical'}),
        _q('r', 'blocked', more: {'priority': 'routine'}),
      ]);
      for (final c in BoardColumn.values) {
        expect(find.text(c.label), findsOneWidget);
      }
      expect(find.text('No one is working on a task'), findsOneWidget);
      expect(find.text('Nothing finished today'), findsOneWidget);
      expect(find.text('Urgent'), findsOneWidget);
      expect(find.text('Critical'), findsOneWidget);
      expect(find.text('Routine'), findsNothing);
    });

    testWidgets('Done today stops at 20, newest first, then Show N older', (tester) async {
      isDesktop = true;
      addTearDown(() => isDesktop = false);
      await pump(tester, [
        for (var i = 0; i < 25; i++) _q('d$i', 'done', age: Duration(minutes: 10 + i), more: {'closureReason': 'no-follow-on'}),
        for (var i = 0; i < 3; i++) _q('old$i', 'done', age: const Duration(days: 2), more: {'closureReason': 'no-follow-on'}),
      ]);
      expect(find.text('Task d0'), findsOneWidget);
      expect(find.text('Task d20', skipOffstage: false), findsNothing, reason: 'the 21st is past the 20');
      // The fourth column's own scroll (each column scrolls on its own).
      await tester.scrollUntilVisible(find.text('Show 8 older'), 300, scrollable: find.byType(Scrollable).at(3));
      expect(find.text('Show 8 older'), findsOneWidget, reason: '5 more from today and 3 older');
      expect(find.text('Task d20'), findsNothing);
    });

    testWidgets('every open card is washed with its status: amber for you, green in progress, red failed; waiting stays plain', (tester) async {
      isDesktop = true;
      addTearDown(() => isDesktop = false);
      await pump(tester, [
        _q('a', 'in-progress', more: {'summary': 'Working card', 'claimedAt': _ago(const Duration(minutes: 1))}),
        _q('b', 'blocked', to: _person, more: {'summary': 'Amber card', 'blockedOn': _person}),
        _q('c', 'blocked', more: {'summary': 'Waiting card'}),
      ]);
      Material card(String text) => tester.widget<Material>(find.ancestor(of: find.text(text), matching: find.byType(Material)).first);
      const k = Tokens.dark;
      expect(card('Working card').color, Status.working.wash(k, k.surface));
      expect(card('Working card').color, isNot(k.surface));
      expect((card('Working card').shape as RoundedRectangleBorder).side.color, k.added);
      expect(card('Waiting card').color, k.surface);
      expect((card('Waiting card').shape as RoundedRectangleBorder).side.color, k.border);
      expect(card('Amber card').color, Tokens.dark.waitFill);
      expect((card('Amber card').shape as RoundedRectangleBorder).side.color, Tokens.dark.waitLine);
    });

    testWidgets('a card that changes column moves there, lit on selected for a second', (tester) async {
      isDesktop = true;
      addTearDown(() => isDesktop = false);
      final before = [_q('a', 'in-progress', more: {'summary': 'Refund endpoint', 'claimedAt': _ago(const Duration(minutes: 1))})];
      await pump(tester, before);
      final progressX = tester.getTopLeft(find.text('Refund endpoint')).dx;
      await pump(tester, [_q('a', 'blocked', more: {'summary': 'Refund endpoint'})]);
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.getTopLeft(find.text('Refund endpoint')).dx, greaterThan(progressX), reason: 'Blocked is the next column');
      Color fill() => tester.widget<Material>(find.descendant(of: find.byType(QueueCard), matching: find.byType(Material)).first).color!;
      expect(fill(), Tokens.dark.selected);
      await tester.pump(const Duration(seconds: 1));
      expect(fill(), Tokens.dark.surface, reason: 'back to the plain surface after a second');
    });

    testWidgets('the phone: count chips over one column at a time, on Waiting for you when anything waits for you, else In progress', (tester) async {
      await pump(tester, [_q('a', 'in-progress'), _q('b', 'pending', to: _person)], size: const Size(390, 844));
      expect(find.text('Blocked'), findsOneWidget);
      expect(find.text('Task b'), findsOneWidget);
      expect(find.text('Task a'), findsNothing);
      expect(find.textContaining('Swipe for'), findsNothing, reason: 'no swipe: the chips choose');
      await tester.tap(find.text('In progress'));
      await tester.pump();
      expect(find.text('Task a'), findsOneWidget);
      expect(find.text('Task b'), findsNothing);
      // A new board: nothing waits for you and nothing is in progress, so it opens on To do.
      await tester.pumpWidget(const SizedBox());
      await pump(tester, [_q('a', 'pending'), _q('c', 'pending')], size: const Size(390, 844));
      expect(find.text('Task a'), findsOneWidget);
      await tester.tap(find.text('Blocked'));
      await tester.pump();
      expect(find.text('Nothing is blocked'), findsOneWidget);
    });
  });

  testWidgets('the dialog: chips, Owner / From / Waiting on (with Show) / Wakes / Asked you, the message, the history', (tester) async {
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    final store = await installFakes();
    final other = _q('b', 'in-progress', more: {'summary': 'Refund endpoint'});
    final q = _q('a', 'blocked', from: 'lead@shop', to: 'reviewer@shop', age: const Duration(hours: 1), more: {
      'summary': 'Review the retry change',
      'body': 'When the endpoint is in, review the retry change.',
      'tags': ['mission:OPR.99.0.5', 'slice:OPR.99.0.5.3', 'area:payments'],
      'blockedOn': 'b',
      'waiting': {'nextBackstop': {'dueAt': _now.add(const Duration(minutes: 20)).toIso8601String(), 'owner': 'reviewer@shop'}},
    });
    QueueItem? shown;
    await tester.pumpWidget(MaterialApp(
      home: phone(
          store,
          Scaffold(
            body: QueueCardDetail(q: q, byId: {'a': q, 'b': other}, now: _now, actions: const SizedBox(), onAnswer: () {}, onShow: (o) => shown = o),
          ),
          width: 800,
          height: 1200),
    ));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    for (final t in ['Blocked', 'OPR.99.0.5.3', 'Routine', 'area:payments']) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    expect(find.text('OPR.99.0.5'), findsNothing, reason: 'the slice chip, not the mission too');
    expect(find.text('reviewer'), findsOneWidget, reason: 'Owner, picked up (no claim time)');
    expect(find.text('lead, 1 h ago'), findsOneWidget);
    expect(find.text('Refund endpoint (builder, in progress)'), findsOneWidget);
    expect(find.textContaining('reviewer in 20 min, at '), findsOneWidget);
    expect(find.text('Asked you'), findsNothing, reason: 'not an ask to you');
    expect(find.text('When the endpoint is in, review the retry change.'), findsOneWidget);
    expect(find.text('Waiting: staging is down'), findsOneWidget, reason: 'the history, newest first');
    await tester.tap(find.text('Show'));
    expect(shown?.id, 'b');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a pending update for you: the sheet reads the whole row, shows the body as Markdown under the full summary, and says Update for you', (tester) async {
    final store = await installFakes();
    const full = 'Release notes: the decisions from today in one place (beta stays open, old builds removed automatically with a notice, the store), what the store needs from you, and what is left';
    final body = '# Release: what you decided today\n\n${List.generate(5, (n) => '- **Decision ${n + 1}:** ${'the reason, in words, ' * 3}').join('\n')}\n\nLast line: nothing else is waiting on you.';
    queueAdded.add({'qitemId': 'u-md', 'summary': full, 'body': body, 'state': 'pending'});
    addTearDown(queueAdded.clear);
    // The board's row carries the summary cut and no body.
    final q = _q('u-md', 'pending', from: 'orch-lead@shop', to: 'human-sam@kernel', more: {'summary': '${full.substring(0, 60)} ...', 'humanIntent': 'update'});
    await tester.pumpWidget(MaterialApp(
      home: phone(store, Scaffold(body: QueueCardDetail(q: q, byId: {'u-md': q}, now: _now, actions: const SizedBox(), onAnswer: () {}, onShow: (_) {})), width: 800, height: 1400),
    ));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text(full), findsOneWidget, reason: 'the whole summary is the title, no ellipsis');
    expect(find.text('Update for you'), findsOneWidget, reason: 'pending is not In progress');
    expect(find.text('In progress'), findsNothing);
    expect(find.text('Release: what you decided today', findRichText: true), findsOneWidget, reason: 'the # heading is rendered, not shown as #');
    expect(find.textContaining('# Release', findRichText: true), findsNothing);
    expect(find.textContaining('Decision 5:', findRichText: true), findsOneWidget);
    expect(find.textContaining('Last line: nothing else is waiting on you.', findRichText: true), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a pending task for a seat reads Not picked up', (tester) async {
    expect(sheetStatus(_q('a', 'pending'), BoardColumn.inProgress), 'Not picked up');
    expect(sheetStatus(_q('a', 'in-progress'), BoardColumn.inProgress), 'In progress');
  });

  testWidgets('the dialog\'s actions stay in view on a short window; a row that leaves the list says so', (tester) async {
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    final store = await installFakes();
    tester.view.physicalSize = const Size(1280, 420);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final q = _q('a', 'in-progress', more: {'summary': 'Review the retry change', 'body': List.filled(40, 'A long message line.').join('\n')});
    final live = ValueNotifier([q]);
    await tester.pumpWidget(MaterialApp(
      home: phone(store, Builder(builder: (context) {
        return Scaffold(body: Center(child: TextButton(
          onPressed: () => showQueueCard(context, id: 'a', live: live, actions: (_) => const Text('Mark done…'), onAnswer: (_) {}),
          child: const Text('open'))));
      }), width: 1280, height: 420),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final action = tester.getRect(find.text('Mark done…'));
    expect(action.bottom, lessThanOrEqualTo(420), reason: 'pinned under the scrolling body, on screen');
    live.value = [];
    await tester.pump();
    expect(find.text('This task is no longer on the board.'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
  });

  test("a blocked row is written 'waiting' everywhere (board, seat card, graph, queue list): grey on an item or outside wait, amber on the person", () {
    expect(stateWord(_q('a', 'blocked')), 'waiting');
    expect(stateWord(_q('a', 'in-progress')), 'in progress');
    expect(stateWord(_q('a', 'failed')), 'failed');
    expect(toneOfStatus(rowStatus(_q('a', 'blocked'), null)), Tone.outline);
    expect(toneOfStatus(rowStatus(_q('a', 'blocked', more: {'blockedOn': _person}), null)), Tone.outline, reason: 'amber needs the feed');
    expect(toneOfStatus(rowStatus(_q('a', 'blocked', more: {'blockedOn': _person}), {'a'})), Tone.hot);
    expect(toneOfStatus(rowStatus(_q('a', 'failed'), null)), Tone.bad);
  });

  test('rowStatus: one rule for the line, the mark and the card: red is what went wrong; waiting on an item or an outside wait is grey; on the person is amber', () {
    final person = _q('p', 'pending', to: _person);
    expect(rowStatus(_q('a', 'failed'), const {}), Status.failed);
    expect(rowStatus(_q('a', 'denied'), const {}), Status.failed);
    expect(rowStatus(_q('a', 'blocked'), const {}), Status.idle, reason: 'blocked with no reason: waiting');
    expect(rowStatus(_q('a', 'blocked', more: {'blockedOn': 'external:ci'}), const {}), Status.idle);
    expect(rowStatus(_q('a', 'blocked', more: {'blockedOn': 'b'}), const {}), Status.idle, reason: 'on another item');
    expect(rowStatus(_q('a', 'blocked', more: {'blockedOn': _person}), const {}), Status.idle, reason: 'not in your feed');
    expect(rowStatus(_q('a', 'blocked', more: {'blockedOn': _person}), {'a'}), Status.needsYou);
    final onAsk = _q('a', 'blocked', more: {'blockedOn': 'p'});
    expect(rowStatus(onAsk, const {}), Status.idle, reason: 'before the read links it');
    OpenRigClient.linkBlockers([onAsk, person]);
    expect(rowStatus(onAsk, const {}), Status.idle, reason: 'the ask itself is the amber card');
    expect(rowStatus(_q('x', 'pending', to: 'human@host'), {'x'}), Status.needsYou, reason: "the person's own ask (in the Needs you feed) is amber");
    expect(rowStatus(_q('x', 'pending', to: 'human@host'), null), Status.idle, reason: 'whose it is is not known yet');
    expect(rowStatus(_q('a', 'in-progress'), const {}), Status.working);
    expect(rowStatus(_q('a', 'done'), const {}), Status.stopped);
  });

  test('the state words are amber for you, green in progress, red when it went wrong, quiet otherwise', () {
    for (final k in [Tokens.light, Tokens.dark]) {
      expect(statusInk(Status.needsYou, k), k.wait);
      expect(statusInk(Status.working, k), k.added);
      expect(statusInk(Status.failed, k), k.removed);
      expect(statusInk(Status.idle, k), k.muted);
      expect(statusInk(Status.stopped, k), k.muted);
    }
  });

  test('a row created blocked starts its history as Created', () {
    final t = QueueTransition.fromJson({'state': 'blocked', 'transitionNote': 'created blocked', 'actorSession': 'lead@shop'});
    expect(historyWhat(t, _q('a', 'blocked', to: 'impl@shop')), 'Created for impl');
  });
}
