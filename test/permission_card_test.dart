import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/ui/blast_radius.dart' show BlastRadius;
import 'package:pocket_rig/ui/chat/permission_dock.dart';
import 'package:pocket_rig/ui/permission_card.dart';
import 'package:pocket_rig/ui/theme.dart';

import 'golden/fixtures.dart' show homelab;

void main() {
  testWidgets('the dock shows the blast row it is given under the command; the card without one (seat sheet) shows none', (tester) async {
    final ask = PermissionAsk(tool: 'Bash', detail: 'rm -rf build');
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Tokens.light, Brightness.light),
      home: Scaffold(
        body: Column(children: [
          PermissionDock(who: 'lead', ask: ask, question: ask.question('lead'), desktop: false, onAllow: () {}, onDeny: () {}, blast: const Text('BLAST')),
          PermissionCard(who: 'lead', ask: ask, answer: const SizedBox()),
        ]),
      ),
    ));
    expect(find.text('BLAST'), findsOneWidget);
  });

  // The Chat dock under a short pane with the longest Blast radius list open: the list gives way, nothing else.
  for (final room in [200.0, 260.0, 300.0, 380.0, 480.0, 700.0]) {
    testWidgets('a ${room.toInt()} px dock with an open 10-row Blast radius list: header, command, label and answers all in view, the list from its first rows', (tester) async {
      BlastRadius.forget();
      SshExec.debugConnect = (_) async => SshExec.fake((cmd) async => '#count 23\n#kb 12\n=build\n${[for (var i = 0; i < 23; i++) '=build/file-$i'].join('\n')}\n');
      addTearDown(() => SshExec.debugConnect = null);
      final ask = PermissionAsk(tool: 'Bash', detail: 'rm -rf build');
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: room),
              child: PermissionDock(
                  who: 'lead',
                  ask: ask,
                  question: ask.question('lead'),
                  desktop: true,
                  short: room < 450, // as the chat decides it, from the pane
                  onAllow: () {},
                  onDeny: () {},
                  where: 'homelab',
                  age: '2m',
                  note: 'Remove the build folder',
                  blast: BlastRadius(host: homelab, ask: ask, cwd: '/w/app', since: 's')),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('Blast radius'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final dock = tester.getRect(find.byType(PermissionDock));
      expect(dock.height, lessThanOrEqualTo(room));
      // The header and the answers are in view on any pane. With room for the card (see need) the command and the label are
      // too, the Blast radius list the only thing that scrolls; a shorter pane scrolls the whole body, from the answers.
      // What the pinned parts need: measured, a short pane 240 (a note up to 40 more), a tall one 300.
      final need = (room < 450 ? 240 : 300) + 40;
      final inView = ['lead wants to run a command', 'homelab', 'Deny', 'Allow once', if (room >= need) ...['Remove the build folder', 'rm -rf build', 'Blast radius'], if (room >= 480) '+ 18 more files'];
      for (final t in inView) {
        final r = tester.getRect(find.text(t));
        expect(r.top, greaterThanOrEqualTo(dock.top), reason: '$t at $room');
        expect(r.bottom, lessThanOrEqualTo(dock.bottom), reason: '$t at $room');
      }
      expect(find.textContaining(RegExp(r'^file-\d+$')).evaluate().length, isNot(1), reason: 'never a lone row at $room: none, or two and up');
      // With room for the summary and the more line the list opens on at least two whole rows; under it, the summary alone (no clipped speck).
      final rows = find.textContaining(RegExp(r'^file-\d+$')).evaluate().length;
      expect(find.byWidgetPredicate((w) => w is Text && RegExp(r'^\+ \d+ more files$').hasMatch(w.data ?? '')), room == 300 ? findsNothing : findsOneWidget, reason: 'the more line at $room (300: pinned with no room for it)');
      if (room >= 380 || room < 300) expect(rows, greaterThanOrEqualTo(2), reason: 'rows at $room');
      if (room == 300) expect(rows, 0, reason: 'rows at $room');
      // Scrolling the list (or the body, on a short pane) never takes the command or the answers away where the card has room.
      await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, -2000));
      await tester.pump();
      for (final t in ['lead wants to run a command', 'Deny', 'Allow once', if (room >= need) ...['rm -rf build', 'Blast radius']]) {
        final r = tester.getRect(find.text(t));
        expect(r.top, greaterThanOrEqualTo(dock.top), reason: '$t after scrolling at $room');
        expect(r.bottom, lessThanOrEqualTo(dock.bottom), reason: '$t after scrolling at $room');
      }
    });
  }

  testWidgets('a short pane: no key hint, and Deny & tell it instead… on the buttons\' row, the buttons their size', (tester) async {
    final ask = PermissionAsk(tool: 'Bash', detail: 'rm -rf build');
    Future<void> pump(bool short) => tester.pumpWidget(MaterialApp(
          theme: buildTheme(Tokens.light, Brightness.light),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: PermissionDock(who: 'lead', ask: ask, question: 'q', desktop: true, short: short, onAllow: () {}, onDeny: () {}, onDenyWithNote: () {}),
            ),
          ),
        ));
    await pump(false);
    final tall = tester.getSize(find.byType(PermissionDock)).height;
    final denyBox = tester.getSize(find.widgetWithText(OutlinedButton, 'Deny'));
    expect(find.textContaining('esc deny'), findsOneWidget);
    expect(tester.getRect(find.text('Deny & tell it instead…')).top, greaterThan(tester.getRect(find.text('Deny')).bottom), reason: 'under the buttons when there is room');
    await pump(true);
    expect(find.textContaining('esc deny'), findsNothing);
    final row = tester.getRect(find.widgetWithText(OutlinedButton, 'Deny'));
    expect(tester.getRect(find.text('Deny & tell it instead…')).center.dy, closeTo(row.center.dy, 4), reason: 'on the buttons\' row');
    expect(tester.getSize(find.widgetWithText(OutlinedButton, 'Deny')), denyBox, reason: 'the buttons keep their size');
    expect(tester.getSize(find.byType(PermissionDock)).height, lessThan(tall - 40), reason: 'saves about 50 px');
  });

  testWidgets('a permission request: a band that says who wants what, the command in the dark block, one filled button; ⌘↵ allows and esc denies',
      (tester) async {
    final semantics = tester.ensureSemantics();
    final log = <String>[];
    final ask = PermissionAsk(tool: 'Bash', detail: 'npm run test:integration');
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Tokens.light, Brightness.light),
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: PermissionDock(
            who: 'lead',
            ask: ask,
            question: ask.question('lead'),
            desktop: true,
            onAllow: () => log.add('allow'),
            onDeny: () => log.add('deny'),
            onAlways: () => log.add('always'),
          ),
        ),
      ),
    ));
    await tester.pump();
    expect(find.text('lead wants to run a command'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Permission request: Allow lead to run this command\\?')), findsOneWidget,
        reason: 'a screen reader still hears the whole question');
    final code = tester.widget<Container>(
        find.descendant(of: find.byType(PermissionCode), matching: find.byType(Container)).first);
    expect((code.decoration! as BoxDecoration).color, Tokens.light.surface, reason: 'the code block is a card-coloured box with a line');
    expect(find.text('npm run test:integration'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Deny'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Always'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Allow once'), findsOneWidget);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(log, ['allow', 'deny']);
    semantics.dispose();
  });
}
