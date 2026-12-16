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
  for (final room in [300.0, 380.0, 480.0, 700.0]) {
    testWidgets('a ${room.toInt()} px dock with an open 10-row Blast radius list: header, command, label and answers all in view, the list from its first rows', (tester) async {
      BlastRadius.forget();
      SshExec.debugConnect = (_) async => SshExec.fake((cmd) async => '#count 23\n#kb 12\n${[for (var i = 0; i < 10; i++) '=build/file-$i'].join('\n')}\n');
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
      // On any pane the card opens on its header, the command and the label; the answers are in view when the card fits, and a
      // short pane scrolls to them.
      for (final t in ['lead wants to run a command', 'homelab', 'Remove the build folder', 'rm -rf build', 'Blast radius', if (room >= 480) ...['Deny', 'Allow once', '+ 18 more']]) {
        final r = tester.getRect(find.text(t));
        expect(r.top, greaterThanOrEqualTo(dock.top), reason: t);
        expect(r.bottom, lessThanOrEqualTo(dock.bottom), reason: t);
      }
      expect(find.text('+ 18 more'), findsOneWidget, reason: 'the more line is there, scrolled to if the pane is short');
      await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, -2000));
      await tester.pump();
      expect(tester.getRect(find.text('Allow once')).bottom, lessThanOrEqualTo(dock.bottom), reason: 'scrolled to the foot: the answers');
    });
  }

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
    expect((code.decoration! as BoxDecoration).color, Tokens.light.termBg, reason: 'the dark code block');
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
