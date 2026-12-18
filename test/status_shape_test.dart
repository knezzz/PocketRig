import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/kit.dart' show AgentRow, labelFor;
import 'package:pocket_rig/ui/project_tally.dart';
import 'package:pocket_rig/ui/app_icon.dart';
import 'package:pocket_rig/ui/status_shape.dart';
import 'package:pocket_rig/data/git_status.dart' show GitStatus, PullRequest;
import 'package:pocket_rig/ui/chat/git_cards.dart' show GitBar;
import 'package:pocket_rig/ui/rig/overview_tab.dart' show eventStatus, prStatus;
import 'package:pocket_rig/ui/rig/progress_tab.dart' show sliceStatus;
import 'package:pocket_rig/ui/rig/work_queue_screen.dart' show queueStatus;
import 'app_icon_finders.dart';
import 'package:pocket_rig/ui/theme.dart';

Seat seat(String activity, {String status = 'running'}) => Seat.fromJson({
      'rigId': 'r1',
      'logicalId': 'a',
      'runtime': 'claude-code',
      'sessionStatus': status,
      'activityState': {'activity': activity},
    });

RigWithSeats rig(List<Seat> seats, {String status = 'running', int attention = 0}) => RigWithSeats(
    Rig(id: 'r1', name: 'conveyor', nodeCount: seats.length, runningCount: seats.length, attentionCount: attention, status: status),
    seats);

Future<RenderObject> _paint(WidgetTester tester, Status s) async {
  await tester.pumpWidget(MaterialApp(theme: buildTheme(Tokens.light, Brightness.light), home: Center(child: StatusShape(s, size: 12))));
  return tester.renderObject(find.descendant(of: find.byType(StatusShape), matching: find.byType(CustomPaint)));
}

void main() {
  group('each status has its own mark', () {
    const k = Tokens.light;
    testWidgets('needs you is an amber triangle, working (and waiting on a shell) a green three-quarter ring', (tester) async {
      final needs = await _paint(tester, Status.needsYou);
      expect(needs, paints..path(color: k.waitDot));
      expect(needs, paintsExactlyCountTimes(#drawCircle, 0));
      for (final st in [Status.working, Status.shell]) {
        final r = await _paint(tester, st);
        expect(r, paints..arc(color: st.color(k), style: PaintingStyle.stroke, sweepAngle: 1.5 * math.pi));
      }
    });

    testWidgets('idle is a grey dot, stopped a grey square, failed a red disc with a cross, unreachable a slashed circle', (tester) async {
      final idle = await _paint(tester, Status.idle);
      expect(idle, paints..circle(color: k.muted, style: PaintingStyle.fill));
      expect(idle, paintsExactlyCountTimes(#drawCircle, 1));
      final stopped = await _paint(tester, Status.stopped);
      expect(stopped, paints..rrect(color: k.muted));
      expect(stopped, paintsExactlyCountTimes(#drawCircle, 0));
      expect(await _paint(tester, Status.failed), paints..circle(color: k.removed)..line()..line());
      final gone = await _paint(tester, Status.unreachable);
      expect(gone, paints..circle(color: k.muted, style: PaintingStyle.stroke)..line(color: k.muted));
      expect(gone, paintsExactlyCountTimes(#drawLine, 1));
    });

    testWidgets('the spinner is still with reduce motion and in the background, and turns otherwise', (tester) async {
      animateStatusSpinners = true;
      addTearDown(() {
        animateStatusSpinners = false;
        windowActive.value = true;
      });
      Future<int> tickers({required bool still}) async {
        await tester.pumpWidget(MaterialApp(
            builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: still), child: child!),
            home: const Center(child: StatusShape(Status.working, size: 12))));
        await tester.pump();
        return tester.binding.transientCallbackCount;
      }

      expect(await tickers(still: true), 0, reason: 'reduce motion');
      expect(tester.renderObject(find.descendant(of: find.byType(StatusShape), matching: find.byType(CustomPaint))),
          paints..arc(sweepAngle: 1.5 * math.pi), reason: 'a still three-quarter ring');
      expect(await tickers(still: false), 0, reason: 'no ticker: a timer steps the ring');
      Matrix4 turn() => tester.firstWidget<Transform>(find.descendant(of: find.byType(StatusShape), matching: find.byType(Transform))).transform;
      final before = turn();
      await tester.pump(const Duration(milliseconds: 100));
      expect(turn(), isNot(before), reason: 'it turns');
      expect(turn(), Matrix4.rotationZ(math.pi / 12), reason: '15 degrees a step: one turn in 2 s');
      windowActive.value = false;
      await tester.pump();
      expect(turn(), Matrix4.identity(), reason: 'in the background it is still');
      await tester.pump(const Duration(seconds: 1));
      expect(tester.binding.hasScheduledFrame, isFalse, reason: 'in the background nothing runs');
    });

    testWidgets('one spinner moves about 12 times a second, not at every vsync', (tester) async {
      animateStatusSpinners = true;
      addTearDown(() => animateStatusSpinners = false);
      await tester.pumpWidget(const MaterialApp(home: Center(child: StatusShape(Status.working, size: 12))));
      await tester.pump();
      Matrix4 turn() => tester.firstWidget<Transform>(find.descendant(of: find.byType(StatusShape), matching: find.byType(Transform))).transform;
      var changes = 0, last = turn();
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (turn() != last) changes++;
        last = turn();
      }
      expect(changes, inInclusiveRange(8, 16), reason: 'new ring positions in 60 vsyncs (about a second); a ticker moves it at every one');
    });

    testWidgets('only working marks spin: an online computer, passed checks and open work are a still ring', (tester) async {
      animateStatusSpinners = true;
      addTearDown(() => animateStatusSpinners = false);
      expect([queueStatus('in-progress'), sliceStatus('active'), prStatus(PullRequest(number: 1, title: 't', state: 'OPEN'))],
          everyElement(Status.ok));
      // History and finished work: nothing there is running now.
      for (final type in ['node.launched', 'node.startup_ready', 'rig.created', 'restore.completed', 'session.stopped', 'seat.failed']) {
        expect(eventStatus(RigEvent(seq: 1, type: type, data: const {})), isNot(anyOf(Status.working, Status.shell)), reason: type);
      }
      expect(eventStatus(RigEvent(seq: 1, type: 'agent.activity', data: const {'activity': {'state': 'running'}})), Status.ok);
      expect([queueStatus('done'), sliceStatus('done')], everyElement(Status.stopped));
      // Passed checks in the chat's git line.
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(body: GitBar(git: GitStatus(pr: PullRequest(number: 1, title: 't', state: 'OPEN', checksPassed: 3)), onTap: () {}))));
      expect(tester.widgetList<StatusShape>(find.byType(StatusShape)).map((m) => m.status), everyElement(Status.ok));
      expect(tester.binding.transientCallbackCount, 0, reason: 'passed checks');
      for (final s in Status.values.where((s) => s != Status.working && s != Status.shell)) {
        await tester.pumpWidget(MaterialApp(home: Center(child: StatusShape(s, size: 12))));
        await tester.pumpAndSettle();
        expect(tester.binding.transientCallbackCount, 0, reason: '$s');
      }
    });

    testWidgets('the mark is read out and shown on hover as its word', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(const MaterialApp(home: Center(child: StatusShape(Status.unreachable))));
      expect(find.bySemanticsLabel('Unreachable'), findsOneWidget);
      expect(find.byTooltip('Unreachable'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('the word is in the state colour', (tester) async {
      await tester.pumpWidget(MaterialApp(theme: buildTheme(k, Brightness.light), home: const StatusWord(Status.needsYou)));
      expect(tester.widget<Text>(find.text('Needs you')).style!.color, k.wait);
    });
  });

  group('a rig shows the most urgent state among its seats', () {
    test('needs you > working > shell > idle > stopped', () {
      expect(rigStatus(rig([seat('working'), Seat(rigId: 'r1', logicalId: 'b', runtime: 'claude-code', needsInput: true)]), null),
          Status.needsYou);
      expect(rigStatus(rig([seat('working')], attention: 1), null), Status.working, reason: 'a daemon item alone is no ask');
      expect(rigStatus(rig([seat('idle-at-prompt'), seat('working')]), null), Status.working);
      expect(rigStatus(rig([seat('idle-at-prompt'), seat('idle-at-prompt')]), null), Status.idle);
      expect(rigStatus(rig([seat('working')], status: 'stopped'), null), Status.stopped);
    });
  });

  test('a seat state has one label, the status label (on shell, not on shell, no tokens)', () {
    for (final st in SeatState.values) {
      expect(labelFor(st), Status.of(st).label);
    }
    expect(labelFor(SeatState.shell), 'Working');
  });

  test('text takes the state color, except idle and stopped, which read muted', () {
    const k = Tokens.dark;
    expect(Status.working.textColor(k), k.added);
    expect(Status.needsYou.textColor(k), k.wait);
    expect(Status.shell.textColor(k), k.added, reason: "a seat on a shell says 'Working': the same word, the same colour (its mark keeps the shell colour)");
    expect(Status.idle.textColor(k), k.muted);
    expect(Status.stopped.textColor(k), k.muted, reason: 'not the mark\'s faint');
  });

  testWidgets('the rig icon carries a labelled status badge; the agent icon is the runtime logo alone', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(const MaterialApp(
      home: Column(children: [StatusIcon.rig(Status.working), StatusIcon.agent(runtime: 'codex')]),
    ));
    expect(appIcon(AppIconKind.rig), findsOneWidget);
    expect(appIcon(AppIconKind.agent), findsNothing);
    expect(find.bySemanticsLabel('Codex'), findsOneWidget);
    expect(find.byTooltip('Codex'), findsOneWidget);
    expect(find.descendant(of: find.byType(StatusIcon).last, matching: find.byType(StatusShape)), findsNothing);
    expect(tester.getSize(find.byType(StatusIcon).first), const Size(28, 28));
    // The badge is at the icon's top right, not level with a tally under the title.
    final box = tester.getRect(find.byType(StatusIcon).first);
    final badge = tester.getCenter(find.descendant(of: find.byType(StatusIcon).first, matching: find.byType(StatusShape)));
    expect(badge.dx, greaterThan(box.center.dx));
    expect(badge.dy, lessThan(box.center.dy));
    handle.dispose();
  });

  testWidgets('a subagent takes its state colour (grey when idle) and a shell is blue, both 17dp; neither has a dot: the state is at the right end of the row',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Column(children: [
        StatusIcon.agent(compact: true),
        StatusIcon.subagent(Status.working),
        StatusIcon.subagent(Status.idle),
        StatusIcon.shell(Status.working),
      ]),
    ));
    const k = Tokens.light;
    final subs = tester.widgetList<AppIcon>(appIcon(AppIconKind.subagent)).toList();
    expect(subs[0].color, Status.working.color(k), reason: 'green while it works');
    expect(subs[1].color, k.muted, reason: 'grey when idle');
    final shell = tester.widget<AppIcon>(appIcon(AppIconKind.shell));
    expect(shell.color, k.shell);
    expect([subs[0].size, shell.size], [17, 17]);
    expect(find.byType(StatusShape), findsNothing, reason: 'the state is on the row, at its right end, for agent and subagent; a shell has none');
  });

  test('the shell icon and every status mark read on every ground the rows sit on: at least 3:1', () {
    double lum(Color c) {
      double f(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
      return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
    }

    double ratio(Color a, Color b) {
      final x = lum(a), y = lum(b);
      return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
    }

    for (final k in [Tokens.light, Tokens.dark]) {
      for (final ground in [k.ground, k.headerFill, k.surface, k.selected]) {
        expect(ratio(k.shell, ground), greaterThanOrEqualTo(3));
        for (final st in Status.values) {
          expect(ratio(st.color(k), ground), greaterThanOrEqualTo(3), reason: '$st on $ground');
        }
      }
    }
  });

  testWidgets('shells and monitors are the accent blue, apart from Working green; the waiting line too', (tester) async {
    for (final k in [Tokens.light, Tokens.dark]) {
      expect(k.shell, k.accent);
      expect(Status.shell.color(k), isNot(Status.working.color(k)));
    }
    await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        home: const Material(child: AgentRow(name: 'lead', status: Status.shell, task: 'monitor: deploy'))));
    expect(tester.widget<Text>(find.text('monitor: deploy')).style!.color, Tokens.light.shell);
  });
}
