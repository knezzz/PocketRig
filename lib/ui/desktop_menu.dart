import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HardwareKeyboard, KeyDownEvent, KeyEvent, LogicalKeyboardKey;

import 'action_rows.dart';
import 'theme.dart';

/// Between two groups of a ⋯ list. The desktop popup draws a separator; the phone sheet leaves it out.
const ActionRow menuBreak = (Icons.horizontal_rule, '', null, null);

bool isMenuBreak(ActionRow r) => r.$2.isEmpty;

Offset _pointer = Offset.zero;
Rect? _button;
DateTime _downAt = DateTime(0);
bool _tracking = false;

/// A key went down since the last pointer press: a menu opened now was opened from the keyboard.
bool _keyed = false;
bool _onKey(KeyEvent e) {
  if (e is KeyDownEvent) _keyed = true;
  return false;
}

/// Where the pointer last went down, and the outermost small box (a button: 48dp or less) a primary press landed on. A menu opened
/// by that press sits under the button; one opened by a right click or a long press starts at the pointer; one opened by a
/// key sits under the focused widget. Call sites stay the same for all of them. Installed at launch (main).
void trackMenuAnchor() {
  // Added again on each call (the removal makes that harmless): a test run clears the keyboard's handlers between tests.
  HardwareKeyboard.instance
    ..removeHandler(_onKey)
    ..addHandler(_onKey);
  if (_tracking) return;
  _tracking = true;
  GestureBinding.instance.pointerRouter.addGlobalRoute((e) {
    if (e is! PointerDownEvent) return;
    _pointer = e.position;
    _keyed = false;
    _downAt = DateTime.now();
    _button = null;
    if (e.buttons != kPrimaryButton) return;
    final hit = HitTestResult();
    GestureBinding.instance.hitTestInView(hit, e.position, e.viewId);
    for (final entry in hit.path) {
      final t = entry.target;
      if (t is RenderBox && t.hasSize && t.size.width <= 48 && t.size.height <= 48) {
        // The path runs inside out: the last small box is the button, not the icon in it. It must hold the pointer: an
        // ancestor can be tiny and its child overflow it (the tiles' flip), and that is not the button.
        final box = t.localToGlobal(Offset.zero) & t.size;
        if (box.inflate(1).contains(e.position)) _button = box;
      }
    }
  });
}

Rect? _next;

/// Puts the next menu under [box], for a caller that knows better than the focus or the pointer where it belongs.
void anchorNextMenu(Rect box) => _next = box;

/// Mac menu rows: 40 high, 16 side padding, a 20 icon and 12 gap, a 14 label; the menu is as wide as its longest label needs
/// (240 to 420, a label past that wraps to a second line), so no label is cut.
const _rowHeight = 40.0, _rowPad = 16.0, _iconGap = 12.0, _minRow = 240.0, _maxRow = 420.0, _menuPad = 4.0;
const _labelStyle = TextStyle(fontFamily: fontText, fontSize: 14, fontWeight: FontWeight.w400);

/// The width of a row for [rows]: the longest label plus icon, gap and padding, between 240 and 420.
double _rowWidth(ActionRows rows) {
  var w = 0.0;
  for (final label in [for (final r in rows.items) if (!isMenuBreak(r)) r.$2, for (final d in rows.danger) d.$1]) {
    final tp = TextPainter(text: TextSpan(text: label, style: _labelStyle), textDirection: TextDirection.ltr, maxLines: 1)..layout();
    if (tp.width > w) w = tp.width;
  }
  return (_rowPad * 2 + 20 + _iconGap + w + 2).clamp(_minRow, _maxRow);
}

double _menuWidthFor(ActionRows rows) => _rowWidth(rows) + 2 * _menuPad;

/// The hovered or arrow-focused row: the ink laid over the menu's own ground, so it reads in both themes (the plain fill
/// token is almost the dark menu's ground).
Color menuHighlight(Tokens k) => Color.alphaBlend(k.ink.withValues(alpha: 0.14), k.surface);

/// The focused widget's box; null when nothing in particular has the focus.
Rect? _focused() {
  final f = FocusManager.instance.primaryFocus;
  return f == null || f is FocusScopeNode || f.context?.mounted != true ? null : f.rect;
}

/// Under the button (or the focused widget, for a key), its right edge on the menu's when it is in the right half of the
/// window, else the left edges together; at the pointer for a right click or a press held long enough to be a long press.
Offset _startFor(BuildContext context, double menuWidth) {
  var b = _next ?? (_keyed ? _focused() : null);
  _next = null;
  if (b == null && DateTime.now().difference(_downAt) <= const Duration(milliseconds: 450)) b = _button;
  if (b == null) return _pointer;
  final right = b.center.dx > MediaQuery.sizeOf(context).width / 2;
  return Offset(right ? b.right - menuWidth : b.left, b.bottom + 4);
}

/// The Mac's ⋯ and right-click menu: a compact popup at the pointer (or at [at]), 28dp rows, an icon, no subtitles, a
/// separator between groups, the destructive actions red and last. Hover, ↑ ↓, Return and Escape are MenuAnchor's. The
/// chosen action runs as the menu closes. The phone shows [showActionSheet] with the same rows.
Future<void> showDesktopMenu(BuildContext context, ActionRows rows, {Offset? at, Listenable? closeWhen}) {
  trackMenuAnchor();
  final done = Completer<void>();
  final start = at ?? _startFor(context, _menuWidthFor(rows));
  late OverlayEntry entry;
  entry = OverlayEntry(
      builder: (_) => _MenuHost(
          rows: rows,
          at: start,
          closeWhen: closeWhen,
          onClosed: () {
            entry.remove();
            done.complete();
          }));
  Overlay.of(context, rootOverlay: true).insert(entry);
  return done.future;
}

class _MenuHost extends StatefulWidget {
  const _MenuHost({required this.rows, required this.at, required this.onClosed, this.closeWhen});
  final ActionRows rows;
  final Offset at;
  final Listenable? closeWhen;
  final VoidCallback onClosed;

  @override
  State<_MenuHost> createState() => _MenuHostState();
}

class _MenuHostState extends State<_MenuHost> {
  final _controller = MenuController();
  final _focus = FocusNode(debugLabel: 'desktop menu');
  // The enabled rows' focus, in order: a first ↓ or ↑ lands on the first or last one, and the menu takes over from there.
  // Made once (a rebuild while the menu is open keeps an arrow-focused row focused).
  late final List<FocusNode> _nodes = List.generate(
      [for (final r in widget.rows.items) if (!isMenuBreak(r) && r.$4 != null) r].length + widget.rows.danger.length,
      (_) => FocusNode());
  var _next = 0;
  var _closed = false;

  void _closeNow() {
    if (mounted && !_closed) _controller.close();
  }

  @override
  void dispose() {
    widget.closeWhen?.removeListener(_closeNow);
    _focus.dispose();
    for (final n in _nodes) {
      n.dispose();
    }
    super.dispose();
  }

  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.escape) {
      _controller.close();
      return KeyEventResult.handled;
    }
    if (_nodes.isNotEmpty && (e.logicalKey == LogicalKeyboardKey.arrowDown || e.logicalKey == LogicalKeyboardKey.arrowUp)) {
      (e.logicalKey == LogicalKeyboardKey.arrowDown ? _nodes.first : _nodes.last).requestFocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void initState() {
    super.initState();
    widget.closeWhen?.addListener(_closeNow);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _controller.open(position: widget.at);
      // The button that opened it holds the focus: take it, so Escape and the arrows reach the menu.
      _focus.requestFocus();
    });
  }

  void _close() {
    if (_closed) return;
    _closed = true;
    // After the frame: the overlay entry is not removed while MenuAnchor is still closing its own.
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.onClosed());
  }

  Widget _item(Tokens k, ActionRow r, double rowW, {bool danger = false}) {
    final (icon, label, why, run) = r;
    final node = run == null ? null : _nodes[_next++];
    final fg = danger ? k.kill : k.ink;
    final item = MenuItemButton(
      focusNode: node,
      onPressed: run,
            style: ButtonStyle(
        minimumSize: WidgetStatePropertyAll(Size(rowW, _rowHeight)),
        maximumSize: WidgetStatePropertyAll(Size(rowW, double.infinity)),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: _rowPad, vertical: 8)),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.standard,
        textStyle: const WidgetStatePropertyAll(_labelStyle),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(3))),
        foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? k.muted : fg),
        iconColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? k.muted : fg),
        backgroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.hovered) || s.contains(WidgetState.focused) ? menuHighlight(k) : Colors.transparent),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 20),
        const SizedBox(width: _iconGap),
        Flexible(child: Text(label, maxLines: 2)),
      ]),
    );
    // The popup has no subtitle line: a row's subtitle is its tooltip.
    return why == null ? item : Tooltip(message: why, waitDuration: const Duration(milliseconds: 600), child: item);
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    _next = 0;
    final items = [for (final r in widget.rows.items) r];
    final rowW = _rowWidth(widget.rows);
    Widget sep() => Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Divider(height: 1, thickness: 1, color: k.divider));
    final children = <Widget>[];
    var gap = false;
    for (final r in items) {
      if (isMenuBreak(r)) {
        gap = children.isNotEmpty;
        continue;
      }
      if (gap) children.add(sep());
      gap = false;
      children.add(_item(k, r, rowW));
    }
    if (widget.rows.danger.isNotEmpty) {
      if (children.isNotEmpty) children.add(sep());
      for (final (label, icon, run) in widget.rows.danger) {
        children.add(_item(k, (icon, label, null, run), rowW, danger: true));
      }
    }
    return Focus(
      focusNode: _focus,
      skipTraversal: true,
      onKeyEvent: _key,
      child: MenuAnchor(
      controller: _controller,
      onClose: _close,
      consumeOutsideTap: true,
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(k.surface),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(8),
        shadowColor: const WidgetStatePropertyAll(Colors.black54),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(_menuPad)),
        minimumSize: WidgetStatePropertyAll(Size(rowW + 2 * _menuPad, 0)),
        side: WidgetStatePropertyAll(BorderSide(color: k.border)),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius))),
      ),
      menuChildren: children,
      builder: (_, __, ___) => const SizedBox.expand(),
    ));
  }
}
