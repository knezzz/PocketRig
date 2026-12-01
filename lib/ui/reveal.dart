import 'package:flutter/material.dart';

import 'theme.dart';

/// [child] opening and closing in size instead of popping in and out: [kMotion] on [kEaseOut], none with reduced motion.
/// Closed, the child is not built at all. The child stays through the closing, so it folds away rather than vanishes. Opening, it is
/// built a frame before it grows (at zero size): a heavy child's first build then runs before the clock starts, and the grow is not
/// eaten by it.
/// [axis] is the way it grows; [alignment] the edge it stays pinned to (a right-hand dock: centerRight).
class Reveal extends StatelessWidget {
  const Reveal({super.key, required this.open, required this.child, this.axis = Axis.vertical, this.alignment = Alignment.topLeft});
  final bool open;
  final Widget child;
  final Axis axis;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(end: open ? 1 : 0),
        duration: motionOf(context),
        curve: kEaseOut,
        child: child,
        builder: (context, v, child) => v == 0 && !open
            ? const SizedBox.shrink()
            : ClipRect(
                // Not clipped at rest: a child may draw outside its box (a drag handle on the edge).
                clipBehavior: v == 1 ? Clip.none : Clip.hardEdge,
                child: Align(
                  alignment: alignment,
                  widthFactor: axis == Axis.horizontal ? v : null,
                  heightFactor: axis == Axis.vertical ? v : null,
                  child: child,
                ),
              ),
      );
}

/// [child] fading in ([kMotionFlip], [kEaseOut]) each time [value] changes: a tab's body after a tap. The child stays mounted and
/// keeps its state (an IndexedStack's other tabs); only its opacity runs. None at first build, none with reduced motion.
class FadeOnChange extends StatefulWidget {
  const FadeOnChange({super.key, required this.value, required this.child});
  final Object? value;
  final Widget child;
  @override
  State<FadeOnChange> createState() => _FadeOnChangeState();
}

class _FadeOnChangeState extends State<FadeOnChange> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: kMotionFlip, value: 1);
  late final _fade = CurvedAnimation(parent: _c, curve: kEaseOut);

  @override
  void didUpdateWidget(FadeOnChange old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && !MediaQuery.disableAnimationsOf(context)) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(opacity: _fade, child: widget.child);
}
