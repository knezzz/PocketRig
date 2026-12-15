import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// What a drag across the chat copies. [SelectionArea] writes the selected pieces one after the other with nothing between them
/// ('an emoji.Pocket rigs', 'NameRoleNotes'), and the message list's own scrollable joins its rows the same way, so each row is a
/// [RowSelection]: inside a row a newline goes between pieces on different lines (paragraphs, list items, code, table rows), a
/// space between a bullet and its text, a tab between pieces side by side (table cells); and a row that is not the first selected
/// one starts with a newline. It reads where each piece is on screen, so the text itself carries no marker.
class SelectionJoin {
  bool _started = false;

  /// True for every row after the first one asked in this pass (a pass is one synchronous collection of the selection).
  bool _next() {
    final next = _started;
    if (!_started) {
      _started = true;
      scheduleMicrotask(() => _started = false);
    }
    return next;
  }
}

/// A chat row whose selected text is joined as above. [join] is shared by all the rows of one list.
class RowSelection extends StatefulWidget {
  const RowSelection({super.key, required this.join, required this.child});
  final SelectionJoin join;
  final Widget child;

  @override
  State<RowSelection> createState() => _RowSelectionState();
}

class _RowSelectionState extends State<RowSelection> {
  late final _delegate = _RowDelegate(widget.join);

  @override
  void dispose() {
    _delegate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SelectionContainer(delegate: _delegate, child: widget.child);
}

class _RowDelegate extends StaticSelectionContainerDelegate {
  _RowDelegate(this.join);
  final SelectionJoin join;

  @override
  SelectedContent? getSelectedContent() {
    final parts = <(Rect, String)>[];
    for (final s in selectables) {
      final c = s.getSelectedContent();
      if (c == null) continue;
      final boxes = s.boundingBoxes;
      if (boxes.isEmpty) {
        parts.add((Rect.zero, c.plainText));
        continue;
      }
      final t = s.getTransformTo(null);
      var r = MatrixUtils.transformRect(t, boxes.first);
      for (final b in boxes.skip(1)) {
        r = r.expandToInclude(MatrixUtils.transformRect(t, b));
      }
      parts.add((r, c.plainText));
    }
    if (parts.isEmpty) return null;
    return SelectedContent(plainText: '${join._next() ? '\n' : ''}${joinSelected(parts)}');
  }
}

/// [parts] in reading order, each with where it is on screen.
String joinSelected(List<(Rect, String)> parts) {
  final out = StringBuffer(parts.first.$2);
  for (var i = 1; i < parts.length; i++) {
    final prev = parts[i - 1].$1, r = parts[i].$1;
    out.write(r.top >= prev.bottom - 2 ? '\n' : (r.left - prev.right > 24 ? '\t' : ' '));
    out.write(parts[i].$2);
  }
  return out.toString();
}
