import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/chat/permission_dock.dart';
import 'package:pocket_rig/ui/permission_card.dart';
import 'package:pocket_rig/ui/theme.dart';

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

  testWidgets('a dock under a height limit keeps its header and its answers in view while a long Blast radius list scrolls', (tester) async {
    final ask = PermissionAsk(tool: 'Bash', detail: 'rm -rf build');
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Tokens.light, Brightness.light),
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 300),
            child: PermissionDock(
                who: 'lead', ask: ask, question: ask.question('lead'), desktop: false, onAllow: () {}, onDeny: () {}, where: 'homelab', age: '2m', blast: const SizedBox(height: 500, child: Text('BLAST'))),
          ),
        ),
      ),
    ));
    final view = tester.getRect(find.byType(PermissionDock));
    expect(tester.takeException(), isNull);
    final title = tester.getRect(find.text('lead wants to run a command'));
    expect(title.top, greaterThanOrEqualTo(view.top), reason: 'the header is whole, at the top of the dock');
    expect(tester.getRect(find.text('homelab')).bottom, lessThan(view.top + 60));
    expect(tester.getRect(find.text('Allow once')).bottom, lessThanOrEqualTo(view.bottom), reason: 'the answers are in view');
    expect(tester.getRect(find.text('Deny')).bottom, lessThanOrEqualTo(view.bottom));
  });

  testWidgets('a dock whose Blast radius list is open at its largest (234 px) on a 640 px pane (the dock takes three quarters) shows the header, the whole command and the answers, scrolled to nothing', (tester) async {
    final ask = PermissionAsk(tool: 'Bash', detail: 'rm -rf build');
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Tokens.light, Brightness.light),
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 480),
            child: PermissionDock(
                who: 'lead', ask: ask, question: ask.question('lead'), desktop: true, onAllow: () {}, onDeny: () {}, where: 'homelab', age: '2m', note: 'Remove the build folder', blast: const SizedBox(height: 234, child: Text('BLAST'))),
          ),
        ),
      ),
    ));
    final dock = tester.getRect(find.byType(PermissionDock));
    for (final t in ['lead wants to run a command', 'Remove the build folder', 'rm -rf build', 'BLAST', 'Deny', 'Allow once']) {
      final r = tester.getRect(find.text(t));
      expect(r.top, greaterThanOrEqualTo(dock.top), reason: t);
      expect(r.bottom, lessThanOrEqualTo(dock.bottom), reason: t);
    }
    expect(tester.state<ScrollableState>(find.byType(Scrollable).first).position.maxScrollExtent, 0, reason: 'nothing scrolls out of sight');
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
