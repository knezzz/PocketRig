import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

/// The text a copy of [range] gives: what the screen shows.
///
/// xterm's own `Buffer.getText` skips every cell that holds no character, so a blank a program made by moving the cursor or
/// erasing (tmux does this for long runs, Claude for table padding and indents) is dropped and the text on both sides runs
/// together. Here such a cell is a space; the second cell of a wide character still is not. Trailing spaces of each line go,
/// and so does a 2-space gutter that every line has (the margin Claude draws its replies in). A terminal soft wrap joins
/// lines as in xterm.
String rangeText(Buffer buffer, BufferRange range) {
  final r = range.normalized;
  final lines = <StringBuffer>[];
  for (final seg in r.toSegments()) {
    if (seg.line < 0 || seg.line >= buffer.height) continue;
    final line = buffer.lines[seg.line];
    if (lines.isEmpty || !(seg.line == r.begin.y || seg.line == 0 || line.isWrapped)) lines.add(StringBuffer());
    final from = (seg.start ?? 0).clamp(0, line.length), to = (seg.end ?? line.length).clamp(0, line.length);
    final out = lines.last;
    for (var i = from; i < to; i++) {
      final cp = line.getCodePoint(i);
      if (cp == 0) {
        if (i > 0 && line.getWidth(i - 1) == 2) continue; // the second half of a wide character
        out.write(' ');
      } else if (i + line.getWidth(i) <= to) {
        out.writeCharCode(cp);
      }
    }
  }
  final text = [for (final l in lines) l.toString().trimRight()];
  final indents = [for (final l in text) if (l.isNotEmpty) l.length - l.trimLeft().length];
  final gutter = indents.isNotEmpty && indents.reduce((a, b) => a < b ? a : b) == 2;
  return text.map((l) => gutter && l.isNotEmpty ? l.substring(2) : l).join('\n');
}

/// Copy, as a key shortcut of the terminal view: its own would copy xterm's text and keep the selection.
class CopyTerminalIntent extends Intent {
  const CopyTerminalIntent();
}

/// The view's default shortcuts, with Copy ours.
Map<ShortcutActivator, Intent> terminalShortcuts() => {
      for (final e in defaultTerminalShortcuts.entries)
        e.key: e.value == CopySelectionTextIntent.copy ? const CopyTerminalIntent() : e.value,
    };

/// Copies the selection of [controller] to the clipboard as [rangeText] says, and clears it, on [CopyTerminalIntent].
class CopyTerminalActions extends StatelessWidget {
  const CopyTerminalActions({super.key, required this.terminal, required this.controller, required this.child});

  final Terminal terminal;
  final TerminalController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) => Actions(
        actions: {
          CopyTerminalIntent: CallbackAction<CopyTerminalIntent>(onInvoke: (_) async {
            final range = controller.selection;
            if (range == null) return null;
            await Clipboard.setData(ClipboardData(text: rangeText(terminal.buffer, range)));
            controller.clearSelection();
            return null;
          }),
        },
        child: child,
      );
}
