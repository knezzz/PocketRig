import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;

import 'theme.dart';

/// [child] opening and closing in size instead of popping in and out: [kMotion] on [kEaseOut], none with reduced motion.
/// Closed, the child is not built at all. The child stays through the closing, so it folds away rather than vanishes.
/// Opening, the child is built at zero height first and the clock starts once that frame has drawn it (a post-frame callback), so a
/// big child's first build (a host's cards: 75 ms measured) is not spent out of the 200 ms. A frame's time stamp is its vsync, so a
/// stall in the frames after it would still be: the clock therefore never advances more than [frameStepCap] in one frame (release
/// and profile builds; the curve and the duration are the app's), and a janky open runs long instead of snapping.
/// [axis] is the way it grows; [alignment] the edge it stays pinned to (a right-hand dock: centerRight).
class Reveal extends StatefulWidget {
  const Reveal(
      {super.key, required this.open, required this.child, this.axis = Axis.vertical, this.alignment = Alignment.topLeft, this.outDuration});
  final bool open;

  /// How long closing takes ([kMotionOut] for something that leaves: what goes is faster than what arrives); [kMotion] when null.
  final Duration? outDuration;
  final Widget child;
  final Axis axis;
  final Alignment alignment;

  /// The most one frame can advance an open or close; null: the frame's whole time (debug builds and tests, where frames are fake
  /// or slow for other reasons).
  @visibleForTesting
  static Duration? frameStepCap = kDebugMode ? null : const Duration(milliseconds: 40);

  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  /// Progress 0..1 along [_from] to [_to]; [_ticker] moves it by [_step] each frame.
  final _p = ValueNotifier<double>(0);
  late final Ticker _ticker = createTicker(_tick);
  late double _from = widget.open ? 1 : 0, _to = _from;
  Duration _duration = kMotion, _last = Duration.zero, _spent = Duration.zero;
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
  double get _v => _p.value >= 1 ? _to : _from + (_to - _from) * kEaseOut.transform(_p.value);

  void _tick(Duration elapsed) {
    final dt = elapsed - _last;
    _last = elapsed;
    final cap = Reveal.frameStepCap;
    _spent += cap != null && dt > cap ? cap : dt;
    if (_spent >= _duration) {
      _ticker.stop();
      _p.value = 1;
    } else {
      _p.value = _spent.inMicroseconds / _duration.inMicroseconds;
    }
  }

  void _run() {
    _ticker.stop();
    _last = _spent = Duration.zero;
    _p.value = 0;
    _ticker.start();
  }

  @override
  void didUpdateWidget(Reveal old) {
    super.didUpdateWidget(old);
    if (old.open == widget.open) return;
    final gen = ++_gen;
    final now = _v;
    _ticker.stop();
    _from = now;
    _to = widget.open ? 1 : 0;
    _duration = motionOf(context, widget.open ? kMotion : (widget.outDuration ?? kMotion));
    if (_duration == Duration.zero) {
      _p.value = 1;
    } else if (!widget.open || now > 0) {
      _run();
    } else {
      // Opening from closed: this frame builds, lays out and paints the child at zero height; the clock starts after it.
      _p.value = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && gen == _gen) _run();
      });
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _p.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _p,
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
