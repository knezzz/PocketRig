import 'package:flutter/material.dart';

import 'theme.dart';

/// [child] opening and closing in size instead of popping in and out: [kMotion] on [kEaseOut], none with reduced motion.
/// Closed, the child is not built at all. The child stays through the closing, so it folds away rather than vanishes.
/// Opening, the child is built at zero height first and the clock starts two frames later: a frame's time stamp is its vsync, so
/// the long frame a big child costs (a host's cards: 75 ms measured) and the late one after it would otherwise be spent out of the
/// 200 ms, and the curve (front-loaded) shows its first 90% in one step. Closing needs none of this.
/// [axis] is the way it grows; [alignment] the edge it stays pinned to (a right-hand dock: centerRight).
class Reveal extends StatefulWidget {
  const Reveal({super.key, required this.open, required this.child, this.axis = Axis.vertical, this.alignment = Alignment.topLeft});
  final bool open;
  final Widget child;
  final Axis axis;
  final Alignment alignment;

  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: kMotion);
  late double _from = widget.open ? 1 : 0, _to = _from;
  int _gen = 0;
  final _childKey = GlobalKey();

  /// The factor the box is laid out at for progress [v]. A child taller than the room it has on screen (from its top to the bottom of
  /// the list it scrolls in, else the window) grows over that room, not over its own height: the eased steps then land on screen.
  /// Measured in the release app (video frames and the box's size per frame): a 1600 px host list in a 337 px room, 0.34 of it
  /// was 541 px, the first frame filled the screen and the open read as one frame. At rest (v == 1) it is the whole child.
  double _factor(double v) {
    if (v >= 1 || widget.axis != Axis.vertical) return v;
    final ro = _childKey.currentContext?.findRenderObject();
    final natural = ro is RenderBox && ro.hasSize ? ro.size.height : 0.0;
    final window = MediaQuery.sizeOf(context).height;
    if (window <= 0 || natural <= 0) return v;
    var room = window;
    try {
      var bottom = window;
      if (Scrollable.maybeOf(context)?.context.findRenderObject() case final RenderBox list when list.hasSize && list.attached) {
        bottom = list.localToGlobal(Offset(0, list.size.height)).dy;
      }
      final self = context.findRenderObject();
      final top = self is RenderBox && self.hasSize && self.attached ? self.localToGlobal(Offset.zero).dy : 0.0;
      room = (bottom - top).clamp(120.0, window);
    } catch (_) {
      // shortcut: an ancestor not laid out yet (a page transition) has no position; the window stands in until it has.
    }
    return natural > room ? v * room / natural : v;
  }

  /// 0..1: where it is now, along [_from] to [_to] on the curve.
  double get _v => _c.value >= 1 ? _to : _from + (_to - _from) * kEaseOut.transform(_c.value);

  @override
  void didUpdateWidget(Reveal old) {
    super.didUpdateWidget(old);
    if (old.open == widget.open) return;
    final gen = ++_gen;
    final now = _v;
    _c.stop();
    _from = now;
    _to = widget.open ? 1 : 0;
    final d = motionOf(context);
    _c.duration = d;
    if (d == Duration.zero) {
      _c.value = 1;
    } else if (!widget.open || now > 0) {
      _c.forward(from: 0);
    } else {
      // Opening from closed: wait out the heavy frame and the late one behind it, then run.
      _c.value = 0;
      final binding = WidgetsBinding.instance;
      binding.addPostFrameCallback((_) {
        binding.addPostFrameCallback((_) {
          if (mounted && gen == _gen) _c.forward(from: 0);
        });
        binding.scheduleFrame();
      });
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        child: KeyedSubtree(key: _childKey, child: widget.child),
        builder: (context, child) {
          final v = _v;
          return v == 0 && !widget.open
              ? const SizedBox.shrink()
              : ClipRect(
                  // Not clipped at rest: a child may draw outside its box (a drag handle on the edge).
                  clipBehavior: v == 1 ? Clip.none : Clip.hardEdge,
                  child: Align(
                    alignment: widget.alignment,
                    widthFactor: widget.axis == Axis.horizontal ? v : null,
                    heightFactor: widget.axis == Axis.vertical ? _factor(v) : null,
                    child: child,
                  ),
                );
        },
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
