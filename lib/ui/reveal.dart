import 'package:flutter/material.dart';

import 'theme.dart';

/// [child] opening and closing in size instead of popping in and out: [kMotion] on [kEaseOut], none with reduced motion.
/// Closed, the child is not built at all. The child stays through the closing, so it folds away rather than vanishes.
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
        builder: (context, v, child) => v == 0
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
