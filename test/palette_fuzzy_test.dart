import 'dart:async';
import 'dart:io' show SocketException;
import 'dart:math' show max, min;

import 'package:dartssh2/dartssh2.dart' show SSHAuthFailError, SSHSocketError;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/api/openrig_client.dart' show OpenRigException;
import 'package:pocket_rig/data/fleet.dart' show fleet;
import 'package:pocket_rig/data/fuzzy.dart';
import 'package:pocket_rig/ssh/host_keys.dart' show HostKeyChangedException;
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/ui/artifact_viewer.dart' show ArtifactViewer;
import 'package:pocket_rig/ui/chat/diff_view.dart' show DiffScreen;
import 'package:pocket_rig/ui/command_palette.dart';
import 'package:pocket_rig/ui/chat_screen.dart' show ChatScreen;
import 'package:pocket_rig/ui/desktop_shell.dart' show panelShows, seatPanelKey;
import 'package:pocket_rig/ui/loose_agent_screen.dart' show LooseAgentScreen;
import 'package:pocket_rig/ui/theme.dart' show Tokens;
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

const _root = '/Users/me/code/app';

/// SSH answers: the project resolves to [root], its listing is [listing]; the rest as the fixtures. Returns the commands run.
Future<List<String>> _fakeFiles(String listing, {String root = _root}) async {
  final cmds = <String>[];
  SshExec.debugConnect = (h) async => SshExec.fake((cmd) async {
        cmds.add(cmd);
        if (cmd.endsWith('&& pwd')) return '$root\n';
        if (cmd.contains('ls-files')) return listing;
        return fakeShell(cmd);
      });
  addTearDown(() => SshExec.debugConnect = null);
  return cmds;
}

/// ⌘K with the panel showing [shown]; lets the files load.
Future<void> _openShown(WidgetTester tester, String shown) async {
  panelShows.value = shown;
  addTearDown(() => panelShows.value = null);
  await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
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

    test('case folds beyond ASCII (É/é, Č/č, Š/š, Ž/ž, Ć/ć), and an upper-case letter after a digit starts a word', () {
      expect(fuzzyScore('é', 'Éclair.md'), isNotNull);
      expect(fuzzyScore('É', 'éclair.md'), isNotNull);
      expect(fuzzyScore('šaša čović', 'Šaša Čović'), isNotNull);
      expect(fuzzyScore('ŽĆ', 'žele_ćup'), isNotNull);
      expect(fuzzyScore('vb', 'v2Beta')!, greaterThan(fuzzyScore('vb', 'v2beta')!));
    });

    test('accents are ignored both ways: c finds č and ć, s š, z ž, d đ, e é; č finds c', () {
      expect(fuzzyScore('sasa', 'Šaša'), isNotNull);
      for (final (q, t) in [('c', 'č'), ('c', 'ć'), ('s', 'š'), ('z', 'ž'), ('d', 'đ'), ('e', 'é'), ('C', 'Č'), ('D', 'Đ')]) {
        expect(fuzzyScore(q, 'x${t}x'), isNotNull, reason: '$q finds $t');
        expect(fuzzyScore(t, 'x${q}x'), isNotNull, reason: '$t finds $q');
      }
      expect(fuzzyScore('cevapcici', 'Ćevapčići.md'), isNotNull);
      expect(fuzzyScore('ćup', 'žele_ćup'), fuzzyScore('cup', 'zele_cup'), reason: 'same score as the plain spelling');
      expect(fuzzyScore('ka', 'kozmetička'), fuzzyScore('ka', 'kozmetika'), reason: 'folding adds no word start after č');
    });

    test('a letter after a non-ASCII letter is mid-word; a case change after one still starts a word', () {
      expect(fuzzyScore('ka', 'kozmetička'), fuzzyScore('ka', 'kozmetika'), reason: 'the a after č is not a word start');
      expect(fuzzyScore('o', 'Čokolada'), fuzzyScore('o', 'Xokolada'));
      expect(fuzzyScore('š', 'čokoladaŠuma')!, greaterThan(fuzzyScore('š', 'čokoladašuma')!), reason: 'Š after a is a hump');
      expect(fuzzyScore('a', 'ČA')!, fuzzyScore('a', 'XA')!, reason: 'upper after upper is not a hump');
      expect(fuzzyScore('b', 'ž-b')!, greaterThan(fuzzyScore('b', 'žxb')!), reason: 'separators still separate');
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

  testWidgets('every line\'s group sits on the same right edge, whatever the label and detail', (tester) async {
    final files = Completer<List<PaletteCommand>>();
    await _open(tester, ['Inbox', 'a much longer label that will need its ellipsis before the end of the line', 'x'],
        files: files.future);
    files.complete([
      const PaletteCommand('File', 'r.ts', Icons.description_outlined, _noop, detail: 'src/r.ts'),
      const PaletteCommand('Session', 'lead', Icons.abc, _noop,
          detail: 'a detail long enough to be cut off well before it reaches the group at the end'),
    ]);
    await tester.pumpAndSettle();
    final right = tester.getRect(_in(find.byType(ListView))).right;
    final edges = {
      for (final g in ['Go to', 'File', 'Session'])
        for (final e in _in(find.text(g)).evaluate()) tester.getRect(find.byWidget(e.widget)).right,
    };
    expect(edges, hasLength(1), reason: 'one right edge for every group tag: $edges');
    expect(edges.single, closeTo(right - 12, 0.5), reason: 'flush right, at the line\'s 12 px inset');
  });

  testWidgets('at the 380 px minimum window a long label and a long group shrink, and every tag stays flush right',
      (tester) async {
    tester.view.physicalSize = const Size(380, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final files = Completer<List<PaletteCommand>>();
    await _open(tester, ['a long label that runs well past what a 380 px window can hold on one line', 'Inbox'],
        files: files.future);
    files.complete([
      const PaletteCommand('Project · pocket-rig-monorepo-tools-and-friends', 'Rename…', Icons.abc, _noop),
      const PaletteCommand('Session', 'another long seat name for a narrow window', Icons.abc, _noop,
          detail: 'conveyor · app · homelab'),
    ]);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'no RenderFlex overflow');
    final right = tester.getRect(_in(find.byType(ListView))).right;
    final edges = {
      for (final g in ['Go to', 'Project · pocket-rig-monorepo-tools-and-friends', 'Session'])
        for (final e in _in(find.text(g)).evaluate()) tester.getRect(find.byWidget(e.widget)).right,
    };
    expect(edges, hasLength(1), reason: '$edges');
    expect(edges.single, closeTo(right - 12, 0.5));
  });

  test('SSH failures read as sentences; a changed host key is named; no exception text', () {
    final lines = {
      for (final e in <Object>[
        HostKeyChangedException(homelab, 'ssh-ed25519', 'SHA256:new'),
        SSHAuthFailError('All authentication methods failed'),
        TimeoutException('connect'),
        const SocketException('Connection refused'),
        SSHSocketError('reset'),
        StateError('odd'),
        OpenRigException('No SSH key saved for homelab. Add one in Hosts.'),
      ])
        e.runtimeType.toString(): sshFailureLine('homelab', e),
    };
    expect(lines, {
      'HostKeyChangedException': "Files not listed: homelab's SSH host key changed.",
      'SSHAuthFailError': 'Files not listed: homelab refused the SSH login.',
      'TimeoutException': "Files not listed: homelab didn't answer over SSH in time.",
      'SocketException': "Files not listed: couldn't reach homelab over SSH.",
      'SSHSocketError': "Files not listed: couldn't reach homelab over SSH.",
      'StateError': 'Files not listed: SSH to homelab failed.',
      'OpenRigException': 'Files not listed: No SSH key saved for homelab. Add one in Hosts.',
    });
  });

  testWidgets('with no match, "Nothing matches." shows above the files note, both left-aligned', (tester) async {
    final files = Completer<List<PaletteCommand>>();
    await _open(tester, ['Inbox'], files: files.future);
    await tester.enterText(_in(find.byType(TextField)), 'zzzq');
    await tester.pumpAndSettle();
    final nothing = _in(find.text('Nothing matches.')), loading = _in(find.text('Loading files…'));
    expect(nothing, findsOneWidget);
    expect(loading, findsOneWidget);
    expect(tester.getRect(nothing).top, lessThan(tester.getRect(loading).top));
    final left = tester.getRect(_palette).left;
    expect(tester.getRect(nothing).left, closeTo(left + 12, 0.5));
    expect(tester.getRect(loading).left, closeTo(left + 12, 0.5));
    files.completeError(Exception('raw'));
    await tester.pumpAndSettle();
    expect(_in(find.text('Nothing matches.')), findsOneWidget);
    expect(_in(find.text('Files not listed: something went wrong.')), findsOneWidget, reason: 'no raw error text');
  });

  testWidgets('the selected line reads in light and dark: its fill stands off the surface', (tester) async {
    double contrast(Color a, Color b) {
      final (x, y) = (a.computeLuminance(), b.computeLuminance());
      return (max(x, y) + 0.05) / (min(x, y) + 0.05);
    }

    // Floors just under what the selection gives (light E3E3E4 on FAFAFA 1.229, dark 434952 on 2E343E 1.380); design's
    // pixel samples of the live build are the real check.
    for (final (k, floor) in [(Tokens.light, 1.22), (Tokens.dark, 1.37)]) {
      expect(contrast(selectionFill(k), k.surface), greaterThanOrEqualTo(floor), reason: '$k');
      expect(contrast(selectionFill(k), k.ink), greaterThanOrEqualTo(6.5), reason: 'the label stays readable on it');
    }
    expect(contrast(Tokens.dark.fill, Tokens.dark.surface), lessThan(1.05), reason: 'why: the old fill vanished in dark');
  });

  testWidgets('the field stays put while the list shrinks', (tester) async {
    await _open(tester, [for (var i = 0; i < 30; i++) 'line $i']);
    final before = tester.getRect(_in(find.byType(TextField))).top;
    await tester.enterText(_in(find.byType(TextField)), 'line 7');
    await tester.pumpAndSettle();
    expect(tester.getRect(_in(find.byType(TextField))).top, before);
    await tester.enterText(_in(find.byType(TextField)), 'zzzq');
    await tester.pumpAndSettle();
    expect(tester.getRect(_in(find.byType(TextField))).top, before);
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
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
    await tester.pumpAndSettle();
    expect(ran, ['two'], reason: 'the keypad Enter runs it too');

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

  testWidgets('after typing, the selected line is in view (r1\'s probe); so is the kept one when files arrive', (tester) async {
    final files = Completer<List<PaletteCommand>>();
    final ran = await _open(tester, [for (var i = 0; i < 100; i++) 'line $i'], files: files.future);
    for (var i = 0; i < 60; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    }
    await tester.pump();
    expect(_visible(tester, 'line 60'), isTrue);
    await tester.enterText(_in(find.byType(TextField)), 'line');
    await tester.pumpAndSettle();
    expect(_visible(tester, 'line 0'), isTrue, reason: 'the selection went to the first line, and the list with it');

    // Select a line far down, then files that rank above it arrive: it stays selected and in view.
    await tester.enterText(_in(find.byType(TextField)), 'ine');
    await tester.pumpAndSettle();
    for (var i = 0; i < 60; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    }
    await tester.pump();
    expect(_visible(tester, 'line 60'), isTrue);
    files.complete([
      for (var i = 0; i < 50; i++) PaletteCommand('File', 'ine-$i', Icons.description_outlined, _noop, detail: 'ine-$i'),
    ]);
    await tester.pumpAndSettle();
    final row = tester.widget(find.ancestor(
        of: _in(find.text('line 60')),
        matching: find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('palette line '))));
    expect(row.key, const ValueKey('palette line 110'), reason: 'the 50 files rank above: the kept line moved down');
    expect(_visible(tester, 'line 60'), isTrue, reason: 'the kept selection was brought back into view');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(ran, ['line 60']);
  });

  testWidgets('one hardware Enter runs once, even if the field also submits; the screen below stays', (tester) async {
    final ran = await _open(tester, ['one', 'two']);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.testTextInput.receiveAction(TextInputAction.done); // what the IME would add, were the key not handled
    await tester.pumpAndSettle();
    expect(ran, ['one']);
    expect(find.text('open'), findsOneWidget, reason: 'the page under the palette was not popped too');
  });

  testWidgets('Ctrl-N keeps the selection in view too', (tester) async {
    final ran = await _open(tester, [for (var i = 0; i < 100; i++) 'line $i']);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    for (var i = 0; i < 50; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(_visible(tester, 'line 50'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(ran, ['line 50']);
  });

  testWidgets('files finishing after the palette closed change nothing', (tester) async {
    final files = Completer<List<PaletteCommand>>();
    final failed = Completer<List<PaletteCommand>>();
    final ran = await _open(tester, ['Inbox'], files: files.future);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    files.complete([const PaletteCommand('File', 'late.md', Icons.description_outlined, _noop)]);
    await tester.pumpAndSettle();
    await _open(tester, ['Inbox'], files: failed.future);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    failed.completeError(Exception('late failure'));
    await tester.pumpAndSettle();
    expect(_palette, findsNothing);
    expect(ran, isEmpty);
    expect(tester.takeException(), isNull);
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
    expect(_in(find.text('Files not listed: something went wrong.')), findsOneWidget);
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
    expect(store.hosts.length, greaterThan(1));
    expect(_in(find.textContaining(RegExp('conveyor · .+ · ${RegExp.escape(store.active!.name)}\$'))), findsWidgets,
        reason: 'detail is rig · project · host, with several hosts');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TilesScreen), findsOneWidget, reason: 'a tiled agent opens enlarged in its rig\'s tiles');
    expect(find.text('Add project folder'), findsWidgets, reason: 'in the content panel: the sidebar stays');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('an Agent line opens that agent in the panel, as its sidebar row does', (tester) async {
    final store = await installFakes();
    showLoose = true;
    await pumpDesktop(tester, store);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final loose = fleet.feedFor(store.active!).projects.expand((p) => p.loose).first;
    await _openShown(tester, 'none');
    await tester.enterText(_in(find.byType(TextField)), loose.name);
    await tester.pumpAndSettle();
    expect(_line(tester, 0), loose.name);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final route = ModalRoute.of(tester.element(find.byWidgetPredicate((w) =>
        (w is ChatScreen && w.loose?.name == loose.name) || (w is LooseAgentScreen && w.agent.name == loose.name))));
    expect(route?.isCurrent, isTrue, reason: 'the agent\'s screen is on top');
    expect(find.text('Add project folder'), findsWidgets, reason: 'in the content panel: the sidebar stays');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a Session line of a host that isn\'t active makes it active and opens there', (tester) async {
    final store = await installFakes();
    await pumpDesktop(tester, store);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await store.select(macbook.id);
    await tester.pump(const Duration(seconds: 1));
    expect(store.active!.id, macbook.id);
    await _openShown(tester, 'none');
    await tester.enterText(_in(find.byType(TextField)), 'lead conveyor homelab');
    await tester.pumpAndSettle();
    expect(_line(tester, 0), 'lead');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(store.active!.id, homelab.id, reason: 'the seat\'s host became the active one');
    expect(find.byType(TilesScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the shown rig\'s project files are lines, special names intact; one opens read-only at its real path, '
      'a changed one its diff, and gh is never asked', (tester) async {
    final store = await installFakes();
    final cmds = await _fakeFiles(
        'README.md\u0000src/rig/router.ts\u0000café.md\u0000a "quoted"\tname.txt\u0000line\nbreak.md\u0000');
    await pumpDesktop(tester, store);
    await _openShown(tester, 'rig:r-conveyor');
    expect(cmds.where((c) => c.contains('git ls-files -z')), hasLength(1), reason: 'listed once, on open, NUL-separated');
    expect(cmds.where((c) => c.contains('gh pr view') || c.contains('pocketrig-status')), isEmpty,
        reason: 'opening the palette reads no git status and asks gh nothing');
    for (final name in ['café.md', 'a "quoted"\tname.txt', 'line\nbreak.md']) {
      await tester.enterText(_in(find.byType(TextField)), name.substring(0, 3));
      await tester.pumpAndSettle();
      expect(_in(find.text(name)), findsOneWidget, reason: 'the name as it is: $name');
    }

    await tester.enterText(_in(find.byType(TextField)), 'quoted');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(tester.widget<ArtifactViewer>(find.byType(ArtifactViewer)).path, '$_root/a "quoted"\tname.txt',
        reason: 'under the resolved project folder, not the login folder');

    await _openShown(tester, 'rig:r-conveyor');
    await tester.enterText(_in(find.byType(TextField)), 'router');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final diff = tester.widget<DiffScreen>(find.byType(DiffScreen));
    expect((diff.root, diff.path), (_root, 'src/rig/router.ts'), reason: 'git status has it changed: its diff');
    expect(cmds.where((c) => c.contains('pocketrig-status')), hasLength(2), reason: 'status read once per pick');
    expect(cmds.where((c) => c.contains('gh pr view')), isEmpty, reason: 'and without gh');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('files come from the project the panel shows: a project, a rig\'s seat, or an agent outside a rig', (tester) async {
    final store = await installFakes();
    showLoose = true;
    await pumpDesktop(tester, store);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final projects = fleet.feedFor(store.active!).projects;
    final conveyor = projects.firstWhere((p) => p.rigs.any((r) => r.rig.id == 'r-conveyor'));
    final looseHome = projects.firstWhere((p) => p.loose.isNotEmpty);
    for (final (shown, path) in [
      ('project:${conveyor.path}', conveyor.path),
      (seatPanelKey(seatFromFixture('r-conveyor', 'lead')), conveyor.path),
      (seatPanelKey(looseHome.loose.first.toSeat()), looseHome.path),
    ]) {
      final cmds = await _fakeFiles('notes-for-scope.md\u0000');
      await _openShown(tester, shown);
      final resolves = cmds.where((c) => c.endsWith('&& pwd')).toList();
      expect(resolves, hasLength(1), reason: shown);
      expect(resolves.single, contains(path), reason: '$shown lists $path');
      await tester.enterText(_in(find.byType(TextField)), 'notes-for-scope');
      await tester.pumpAndSettle();
      expect(_line(tester, 0), 'notes-for-scope.md', reason: shown);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a project with no files says so', (tester) async {
    final store = await installFakes();
    await _fakeFiles('');
    await pumpDesktop(tester, store);
    await _openShown(tester, 'rig:r-conveyor');
    expect(_in(find.text('No files listed in this project.')), findsOneWidget);
    expect(_in(find.text('Loading files…')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a missing project folder says so, and lists nothing from the login folder', (tester) async {
    final store = await installFakes();
    final cmds = await _fakeFiles('notes.txt\u0000', root: '');
    await pumpDesktop(tester, store);
    await _openShown(tester, 'rig:r-conveyor');
    expect(_in(find.textContaining('Files not listed: the folder')), findsOneWidget);
    expect(_in(find.textContaining('is missing')), findsOneWidget);
    expect(_in(find.text('notes.txt')), findsNothing);
    expect(cmds.where((c) => c.contains('ls-files')), isEmpty, reason: 'no listing ran');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('an SSH failure is a plain sentence naming the host, without the exception\'s text', (tester) async {
    final store = await installFakes();
    SshExec.debugConnect = (h) async => throw const SocketException('Connection refused');
    addTearDown(() => SshExec.debugConnect = null);
    await pumpDesktop(tester, store);
    await _openShown(tester, 'rig:r-conveyor');
    expect(_in(find.text("Files not listed: couldn't reach ${store.active!.name} over SSH.")), findsOneWidget);
    expect(_in(find.textContaining('SocketException')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a failed git ls-files says so instead of "no files"', (tester) async {
    final store = await installFakes();
    await _fakeFiles('@@pocketrig-list-failed\n');
    await pumpDesktop(tester, store);
    await _openShown(tester, 'rig:r-conveyor');
    expect(_in(find.text('Files not listed: git ls-files failed.')), findsOneWidget);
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
