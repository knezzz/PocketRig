import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart' show fleet;
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/ui/artifact_viewer.dart' show ArtifactViewer;
import 'package:pocket_rig/ui/command_palette.dart';
import 'package:pocket_rig/ui/desktop_shell.dart' show panelShows;
import 'package:pocket_rig/ui/tiles_screen.dart' show TilesScreen;

import 'desktop_test.dart' show pumpDesktop;
import 'golden/fixtures.dart';

final _palette = find.byKey(const ValueKey('command palette'));
Finder _in(Finder f) => find.descendant(of: _palette, matching: f);

/// The palette on its own over [commands]; returns the labels that ran.
Future<List<String>> _open(WidgetTester tester, List<String> labels, {Future<List<PaletteCommand>>? files}) async {
  final ran = <String>[];
  await tester.pumpWidget(MaterialApp(
      home: Builder(
          builder: (c) => TextButton(
              onPressed: () => showCommandPalette(
                  c, [for (final l in labels) PaletteCommand('Go to', l, Icons.folder_outlined, () => ran.add(l))],
                  files: files),
              child: const Text('open')))));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return ran;
}

/// The label of the palette's [i]th line as laid out.
String _line(WidgetTester tester, int i) =>
    (tester.widget<Text>(find.descendant(of: find.byKey(ValueKey('palette line $i')), matching: find.byType(Text)).at(0))).data!;

bool _visible(WidgetTester tester, String label) {
  final f = _in(find.text(label));
  if (f.evaluate().isEmpty) return false;
  final list = tester.getRect(_in(find.byType(ListView)));
  final r = tester.getRect(f);
  return r.top >= list.top - 0.5 && r.bottom <= list.bottom + 0.5;
}

void main() {
  group('fuzzyScore', () {
    test('matches the query\'s letters in order, anywhere, any case', () {
      expect(fuzzyScore('fzch', 'feature-fuzzy-chat'), isNotNull);
      expect(fuzzyScore('FFC', 'feature-fuzzy-chat'), isNotNull);
      expect(fuzzyScore('hcf', 'feature-fuzzy-chat'), isNull, reason: 'out of order');
      expect(fuzzyScore('fzq', 'feature-fuzzy-chat'), isNull, reason: 'q is not there');
      expect(fuzzyScore('', 'anything'), 0);
    });

    test('runs together beat scattered letters; word starts beat the middle of words', () {
      expect(fuzzyScore('chat', 'chat')!, greaterThan(fuzzyScore('chat', 'c-h-a-t')!));
      expect(fuzzyScore('chat', 'fuzzy-chat')!, greaterThan(fuzzyScore('chat', 'xchatx')!));
      expect(fuzzyScore('fc', 'fuzzy-chat')!, greaterThan(fuzzyScore('fc', 'xfxc')!));
      expect(fuzzyScore('cs', 'chatScreen')!, greaterThan(fuzzyScore('cs', 'chatscreen')!), reason: 'camelCase starts a word');
    });

    test('the best alignment wins, not the first one found', () {
      // A greedy match takes the 'c' of 'conveyor'; the best one takes 'chat' as a run.
      expect(fuzzyScore('chat', 'conveyor-chat'), fuzzyScore('chat', 'x-chat'), reason: 'the c of conveyor is skipped');
    });
  });

  group('paletteRank', () {
    const a = PaletteCommand('Go to', 'Inbox', Icons.inbox, _noop);
    const b = PaletteCommand('Session', 'lead', Icons.abc, _noop, detail: 'conveyor · app');
    const c = PaletteCommand('Session', 'conveyor-qa', Icons.abc, _noop, detail: 'review · app');

    test('an empty query keeps the given order', () {
      expect(paletteRank([a, b, c], ''), [a, b, c]);
    });

    test('a label hit outranks the same letters in a detail; misses go', () {
      expect(paletteRank([a, b, c], 'conv'), [c, b]);
      expect(paletteRank([a, b, c], 'zzz'), isEmpty);
    });

    test('every word has to match somewhere', () {
      expect(paletteRank([a, b, c], 'lead conveyor'), [b]);
    });
  });

  testWidgets('a fuzzy query ranks the expected line first', (tester) async {
    await _open(tester, ['Hosts and settings', 'feature-fuzzy-chat', 'fuzz-tests', 'Inbox']);
    await tester.enterText(_in(find.byType(TextField)), 'fzch');
    await tester.pumpAndSettle();
    expect(_line(tester, 0), 'feature-fuzzy-chat');
    await tester.enterText(_in(find.byType(TextField)), 'fuzz');
    await tester.pumpAndSettle();
    expect(_line(tester, 0), 'fuzz-tests', reason: 'a run at a word start beats letters spread out');
  });

  testWidgets('↓↓⏎ runs the third line; Ctrl-N / Ctrl-P move too; Esc closes', (tester) async {
    var ran = await _open(tester, ['one', 'two', 'three', 'four']);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(ran, ['three']);
    expect(_palette, findsNothing);

    ran = await _open(tester, ['one', 'two', 'three', 'four']);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(ran, ['three']);

    ran = await _open(tester, ['one', 'two']);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp); // wraps to the last
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(ran, ['two']);

    ran = await _open(tester, ['one', 'two']);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_palette, findsNothing);
    expect(ran, isEmpty);
  });

  testWidgets('typing resets the selection to the best match', (tester) async {
    final ran = await _open(tester, ['alpha', 'beta', 'gamma']);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.enterText(_in(find.byType(TextField)), 'gam');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(ran, ['gamma']);
  });

  testWidgets('the selected line stays in view in a long list, both ways', (tester) async {
    final labels = [for (var i = 0; i < 100; i++) 'line $i'];
    final ran = await _open(tester, labels);
    expect(_visible(tester, 'line 40'), isFalse);
    for (var i = 0; i < 40; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    }
    await tester.pump();
    expect(_visible(tester, 'line 40'), isTrue, reason: '↓ scrolled the selection into view');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(_visible(tester, 'line 41'), isTrue);
    for (var i = 0; i < 41; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    }
    await tester.pump();
    expect(_visible(tester, 'line 0'), isTrue, reason: '↑ scrolled back up');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp); // wraps to the bottom
    await tester.pump();
    expect(_visible(tester, 'line 99'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(ran, ['line 99']);
  });

  testWidgets('a mouse resting over the list doesn\'t take the keyboard\'s selection; moving it does', (tester) async {
    final ran = await _open(tester, ['one', 'two', 'three']);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: tester.getCenter(_in(find.text('three'))));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(ran, ['two'], reason: 'the keyboard\'s line ran, not the one under the pointer');

    final ran2 = await _open(tester, ['one', 'two', 'three']);
    await mouse.moveTo(tester.getCenter(_in(find.text('one'))));
    await mouse.moveTo(tester.getCenter(_in(find.text('three'))));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(ran2, ['three']);
  });

  testWidgets('files join when they arrive, under a quiet loading line; a failure says so', (tester) async {
    final files = Completer<List<PaletteCommand>>();
    await _open(tester, ['Inbox'], files: files.future);
    expect(_in(find.text('Inbox')), findsOneWidget, reason: 'commands show at once');
    expect(_in(find.text('Loading files…')), findsOneWidget);
    files.complete([const PaletteCommand('File', 'router.ts', Icons.description_outlined, _noop, detail: 'src/rig/router.ts')]);
    await tester.pumpAndSettle();
    expect(_in(find.text('router.ts')), findsOneWidget);
    expect(_in(find.text('Loading files…')), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    final failed = Completer<List<PaletteCommand>>();
    await _open(tester, ['Inbox'], files: failed.future);
    failed.completeError(Exception('connection refused'));
    await tester.pumpAndSettle();
    expect(_in(find.textContaining('Files not listed: SSH failed')), findsOneWidget);
  });

  testWidgets('every agent is a Session or Agent line, and picking one opens it as the sidebar does', (tester) async {
    final store = await installFakes();
    showLoose = true;
    await pumpDesktop(tester, store);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    panelShows.value = null;
    addTearDown(() => panelShows.value = null);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();

    final loose = fleet.feedFor(store.active!).projects.expand((p) => p.loose).first;
    await tester.enterText(_in(find.byType(TextField)), loose.name);
    await tester.pumpAndSettle();
    expect(_line(tester, 0), loose.name);
    expect(_in(find.text('Agent')), findsWidgets);

    await tester.enterText(_in(find.byType(TextField)), 'lead conveyor');
    await tester.pumpAndSettle();
    expect(_line(tester, 0), 'lead');
    expect(_in(find.textContaining('conveyor ·')), findsWidgets, reason: 'detail is rig · project (· host)');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TilesScreen), findsOneWidget, reason: 'a tiled agent opens enlarged in its rig\'s tiles');
    expect(find.text('Add project folder'), findsWidgets, reason: 'in the content panel: the sidebar stays');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the shown rig\'s project files are lines; one opens read-only', (tester) async {
    final store = await installFakes();
    final cmds = <String>[];
    SshExec.debugConnect = (h) async => SshExec.fake((cmd) async {
          cmds.add(cmd);
          if (cmd.contains('git ls-files')) return 'src/rig/router.ts\nREADME.md\n';
          return fakeShell(cmd);
        });
    addTearDown(() => SshExec.debugConnect = null);
    await pumpDesktop(tester, store);
    panelShows.value = 'rig:r-conveyor';
    addTearDown(() => panelShows.value = null);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(cmds.where((c) => c.contains('git ls-files')), hasLength(1), reason: 'listed once, on open');
    await tester.enterText(_in(find.byType(TextField)), 'readme');
    await tester.pumpAndSettle();
    expect(_line(tester, 0), 'README.md');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(ArtifactViewer), findsOneWidget);
    expect((tester.widget<ArtifactViewer>(find.byType(ArtifactViewer))).path, endsWith('/README.md'));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('nothing shown: no file lines and no SSH listing', (tester) async {
    final store = await installFakes();
    final cmds = <String>[];
    SshExec.debugConnect = (h) async => SshExec.fake((cmd) async {
          cmds.add(cmd);
          return fakeShell(cmd);
        });
    addTearDown(() => SshExec.debugConnect = null);
    await pumpDesktop(tester, store);
    panelShows.value = null;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    expect(_in(find.text('Loading files…')), findsNothing);
    expect(cmds.where((c) => c.contains('git ls-files')), isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}

void _noop() {}
