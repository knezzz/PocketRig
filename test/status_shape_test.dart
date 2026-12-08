import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/kit.dart' show labelFor;
import 'package:pocket_rig/ui/project_tally.dart';
import 'package:pocket_rig/ui/app_icon.dart';
import 'package:pocket_rig/ui/status_shape.dart';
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
    testWidgets('needs you is an amber dot', (tester) async {
      final r = await _paint(tester, Status.needsYou);
      expect(r, paints..circle(color: k.waitDot, style: PaintingStyle.fill));
      expect(r, paintsExactlyCountTimes(#drawCircle, 1));
    });

    testWidgets('working (and waiting on a shell) is a green ring with a centre dot, drawn whole', (tester) async {
      for (final s in [Status.working, Status.shell]) {
        final r = await _paint(tester, s);
        expect(r, paints..circle(color: k.added, style: PaintingStyle.stroke)..circle(color: k.added, style: PaintingStyle.fill));
        expect(r, paintsExactlyCountTimes(#drawArc, 0), reason: 'an arc\'s seam read as a C');
      }
    });

    testWidgets('idle is a grey ring, stopped a grey dash, failed a red dot with a bar', (tester) async {
      final idle = await _paint(tester, Status.idle);
      expect(idle, paints..circle(color: k.muted, style: PaintingStyle.stroke));
      expect(idle, paintsExactlyCountTimes(#drawCircle, 1));
      final stopped = await _paint(tester, Status.stopped);
      expect(stopped, paints..rect(color: k.muted));
      expect(stopped, paintsExactlyCountTimes(#drawCircle, 0));
      expect(await _paint(tester, Status.failed), paints..circle(color: k.removed)..rect());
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
    expect(Status.shell.textColor(k), k.shell);
    expect(Status.idle.textColor(k), k.muted);
    expect(Status.stopped.textColor(k), k.muted, reason: 'not the mark\'s faint');
  });

  testWidgets('the rig and agent icons differ and carry one labelled status badge', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Column(children: [StatusIcon.rig(Status.working), StatusIcon.agent(Status.needsYou)]),
    ));
    expect(appIcon(AppIconKind.rig), findsOneWidget);
    expect(appIcon(AppIconKind.agent), findsNothing);
    expect(find.bySemanticsLabel('Working'), findsOneWidget);
    expect(find.bySemanticsLabel('Agent, Needs you'), findsOneWidget, reason: 'an agent\'s icon is its state mark');
    expect(tester.getSize(find.byType(StatusIcon).first), const Size(28, 28));
    // The badge is at the icon's top right, not level with a tally under the title.
    final box = tester.getRect(find.byType(StatusIcon).first);
    final badge = tester.getCenter(find.descendant(of: find.byType(StatusIcon).first, matching: find.byType(StatusShape)));
    expect(badge.dx, greaterThan(box.center.dx));
    expect(badge.dy, lessThan(box.center.dy));
  });

  testWidgets('a subagent takes its state colour (grey when idle) and a shell is blue, both 17dp; the subagent has a state dot, the shell none: its blue icon is enough',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Column(children: [
        StatusIcon.agent(Status.working, compact: true),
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
    expect(shell.color, k.terminal);
    expect([subs[0].size, shell.size], [17, 17]);
    expect(find.byType(StatusShape), findsNWidgets(3), reason: 'the agent\'s mark and the subagents\' dots; a shell has none');
    expect(find.descendant(of: find.byType(StatusIcon).last, matching: find.byType(StatusShape)), findsNothing, reason: 'a shell row has no green (or any) dot');
  });

  test('the shell icon reads on every ground the rows sit on: at least 3:1', () {
    double lum(Color c) {
      double f(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
      return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
    }

    double ratio(Color a, Color b) {
      final x = lum(a), y = lum(b);
      return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
    }

    for (final k in [Tokens.light, Tokens.dark]) {
      for (final ground in [k.ground, k.headerFill, k.surface]) {
        expect(ratio(k.terminal, ground), greaterThanOrEqualTo(3));
      }
    }
  });
}
