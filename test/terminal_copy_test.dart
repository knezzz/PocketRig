import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/terminal/copy_text.dart';
import 'package:xterm/xterm.dart';

String copied(Terminal t, {int x0 = 0, int y0 = 0, int? x1, int? y1}) => rangeText(
    t.buffer, BufferRangeLine(CellOffset(x0, y0), CellOffset(x1 ?? t.viewWidth, y1 ?? t.buffer.height - 1)));

void main() {
  test('a blank made by moving the cursor is copied as spaces; xterm drops it', () {
    final t = Terminal()..resize(40, 5);
    t.write('a\x1b[5Cb');
    expect(t.buffer.getText(), contains('ab'), reason: 'the bug: xterm glues the two sides');
    expect(copied(t, y1: 0), 'a     b');
  });

  test('indent and table padding made by cursor moves and erases survive; trailing spaces do not', () {
    final t = Terminal()..resize(40, 6);
    t.write('def f():   \r\n\x1b[10Cprint(1)\x1b[3C\r\n\x1b[2K\x1b[1C|\x1b[4CNotes\x1b[4C|\x1b[3C');
    expect(copied(t, y1: 2), 'def f():\n          print(1)\n |    Notes    |');
  });

  test('a wide character is not followed by a space; a soft wrap joins its lines', () {
    final t = Terminal()..resize(10, 4);
    t.write('日本語 x');
    expect(copied(t, y1: 0), '日本語 x');
    final w = Terminal()..resize(10, 4);
    w.write('abcdefghijklmnopqrstu');
    expect(copied(w, y1: 2), 'abcdefghijklmnopqrstu');
  });

  test('a 2-space gutter every line has is dropped, only exactly 2', () {
    final t = Terminal()..resize(30, 6);
    t.write('  one\r\n  \r\n    two\r\n  three');
    expect(copied(t, y1: 3), 'one\n\n  two\nthree');
    final u = Terminal()..resize(30, 6);
    u.write('  one\r\nthree\r\n    four');
    expect(copied(u, y1: 2), '  one\nthree\n    four', reason: 'a line without it: no gutter');
    final v = Terminal()..resize(30, 6);
    v.write('    one\r\n    two');
    expect(copied(v, y1: 1), '    one\n    two', reason: 'a 4-space indent is the text\'s own');
  });

  testWidgets('Ctrl+Shift+C copies the screen text and clears the selection', (tester) async {
    final t = Terminal()..resize(30, 4);
    t.write('a\x1b[5Cb');
    final c = TerminalController();
    String? clip;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clip = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(MaterialApp(
        home: CopyTerminalActions(
            terminal: t,
            controller: c,
            child: TerminalView(t, controller: c, autofocus: true, shortcuts: terminalShortcuts()))));
    await tester.pump();
    c.setSelection(t.buffer.createAnchor(0, 0), t.buffer.createAnchor(10, 0));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(clip, 'a     b');
    expect(c.selection, isNull);
  });
}
