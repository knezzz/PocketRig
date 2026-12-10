import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart' show TerminalView;

import 'theme.dart';

/// The app's one keyboard focus mark: a 2px accent ring around whatever has the focus, drawn over everything from the root, so
/// no widget styles its own. It shows while Flutter's highlight mode is traditional and the last thing the person did was a key,
/// not a press of a mouse or finger; typing in a field or terminal does not count (Tab and Escape do). Only what Enter can activate is ringed (every
/// InkWell and button), never a bare Focus that holds keys for a card, panel or dialog. A field and a terminal keep their cursor.
class FocusRing extends StatefulWidget {
  const FocusRing({super.key, required this.child});
  final Widget child;

  @override
  State<FocusRing> createState() => _FocusRingState();
}

class _FocusRingState extends State<FocusRing> {
  /// Alone, or with ⌘ or ⌃ held, a key says nothing about moving around with the keyboard.
  static final _modifiers = {
    LogicalKeyboardKey.shiftLeft,
    LogicalKeyboardKey.shiftRight,
    LogicalKeyboardKey.altLeft,
    LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.metaLeft,
    LogicalKeyboardKey.metaRight,
  };

  final _ring = ValueNotifier<RRect?>(null);
  bool _keyboard = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    FocusManager.instance.addListener(_look);
    WidgetsBinding.instance.addPostFrameCallback(_follow);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    FocusManager.instance.removeListener(_look);
    _ring.dispose();
    super.dispose();
  }

  /// These leave a field or close what holds it, so they count even from one.
  static final _leaving = {LogicalKeyboardKey.tab, LogicalKeyboardKey.escape};

  bool _onKey(KeyEvent e) {
    final keys = HardwareKeyboard.instance;
    if (e is KeyDownEvent &&
        !_modifiers.contains(e.logicalKey) &&
        !keys.isMetaPressed &&
        !keys.isControlPressed &&
        (_leaving.contains(e.logicalKey) || !_typing(FocusManager.instance.primaryFocus?.context))) {
      _keyboard = true;
      _look();
    }
    return false;
  }

  void _onPointer(PointerEvent e) {
    if (e is PointerDownEvent) {
      _keyboard = false;
      _look();
    }
  }

  void _look() => WidgetsBinding.instance.ensureVisualUpdate();

  /// After every frame, so the ring follows a scroll, an animation or a resize; it asks for no frames of its own.
  void _follow(Duration _) {
    if (!mounted) return;
    final shown = _keyboard && FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    _ring.value = shown ? _around(FocusManager.instance.primaryFocus) : null;
    WidgetsBinding.instance.addPostFrameCallback(_follow);
  }

  bool _typing(BuildContext? at) =>
      at != null &&
      at.mounted &&
      (at.findAncestorWidgetOfExactType<EditableText>() != null || at.findAncestorWidgetOfExactType<TerminalView>() != null);

  RRect? _around(FocusNode? f) {
    final at = f?.context;
    if (f == null || f is FocusScopeNode || at == null || !at.mounted || _typing(at)) return null;
    if (at.findAncestorWidgetOfExactType<Actions>()?.actions.containsKey(ActivateIntent) != true) return null;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    var rect = f.rect;
    final shape = at.findAncestorWidgetOfExactType<Material>()?.shape;
    final radius = switch (shape) {
      StadiumBorder() || CircleBorder() => rect.height / 2,
      RoundedRectangleBorder(:final borderRadius) => borderRadius.resolve(TextDirection.ltr).topLeft.x,
      _ => kRadius.toDouble(),
    };
    // Scrolled out of a list (or of the list that list is in), it is not drawn over what is around it.
    for (var s = Scrollable.maybeOf(at); s != null; s = Scrollable.maybeOf(s.context)) {
      final list = s.context.findRenderObject();
      if (list is RenderBox && list.hasSize) rect = rect.intersect(list.localToGlobal(Offset.zero) & list.size);
    }
    if (rect.width <= 2 || rect.height <= 2) return null;
    // Inside the widget's own edge, so a row flush with the window keeps all four sides.
    return RRect.fromRectAndRadius(rect.shift(-box.localToGlobal(Offset.zero)), Radius.circular(radius)).deflate(1);
  }

  @override
  Widget build(BuildContext context) =>
      CustomPaint(foregroundPainter: FocusRingPainter(_ring, Tokens.of(context).accent), child: widget.child);
}

@visibleForTesting
class FocusRingPainter extends CustomPainter {
  FocusRingPainter(this.ring, this.color) : super(repaint: ring);
  final ValueNotifier<RRect?> ring;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final r = ring.value;
    if (r == null) return;
    canvas.drawRRect(
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = color);
  }

  @override
  bool shouldRepaint(FocusRingPainter old) => old.color != color || old.ring != ring;
}
