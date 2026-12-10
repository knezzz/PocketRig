import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart' show TerminalView;

import 'theme.dart';

/// The app's one keyboard focus mark: a 2px accent ring around whatever has the focus, drawn over everything from the root, so
/// no widget styles its own. It shows from the first Tab or arrow key and goes at the next press of a mouse or finger. A text
/// field and a terminal keep their cursor as their mark.
class FocusRing extends StatefulWidget {
  const FocusRing({super.key, required this.child});
  final Widget child;

  @override
  State<FocusRing> createState() => _FocusRingState();
}

class _FocusRingState extends State<FocusRing> {
  static final _moves = {
    LogicalKeyboardKey.tab,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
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

  bool _onKey(KeyEvent e) {
    if (e is KeyDownEvent && _moves.contains(e.logicalKey)) {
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
    _ring.value = _keyboard ? _around(FocusManager.instance.primaryFocus) : null;
    WidgetsBinding.instance.addPostFrameCallback(_follow);
  }

  RRect? _around(FocusNode? f) {
    final at = f?.context;
    if (f == null || f is FocusScopeNode || at == null || !at.mounted) return null;
    if (at.findAncestorWidgetOfExactType<EditableText>() != null || at.findAncestorWidgetOfExactType<TerminalView>() != null) {
      return null;
    }
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    var rect = f.rect;
    // A whole page or panel that holds the focus for its shortcuts is not a thing to ring.
    if (rect.width * rect.height > box.size.width * box.size.height / 2) return null;
    final shape = at.findAncestorWidgetOfExactType<Material>()?.shape;
    final radius = switch (shape) {
      StadiumBorder() || CircleBorder() => rect.height / 2,
      RoundedRectangleBorder(:final borderRadius) => borderRadius.resolve(TextDirection.ltr).topLeft.x,
      _ => kRadius.toDouble(),
    };
    // Scrolled out of its list, it is not drawn over what is above or below.
    final list = Scrollable.maybeOf(at)?.context.findRenderObject();
    if (list is RenderBox && list.hasSize) rect = rect.intersect(list.localToGlobal(Offset.zero) & list.size);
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
