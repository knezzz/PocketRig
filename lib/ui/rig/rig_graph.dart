import 'dart:math' show max;
import '../../data/fleet.dart' show HostFeed;
import '../questions_tab.dart' show activeFeedOf, statusOf, withFeed;
import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;

import '../../models.dart';
import '../common.dart' show ago;
import '../main_agent.dart' show MainMarkOfSeat;
import '../kit.dart' show FitSpans, Tone, toneColor;
import 'queue_board.dart' show rowStatus, stateWord;
import '../status_shape.dart';
import '../theme.dart';
import 'graph_model.dart';
import 'graph_router.dart';

/// The rig's graph: pods as framed columns, a card per seat with the task it is on, and right-angle wires between them in the
/// colour of what they carry (see [WireKind]). A tap selects a seat: its wires go to full strength and the rest fade, its observes
/// wires show; a tap on the selected seat opens it.
class RigGraph extends StatefulWidget {
  const RigGraph({super.key, required this.seats, required this.topology, required this.queue, required this.onOpen, this.onMore, this.onTask, this.onPeek, this.settled = true, this.height, this.fitAll = false});

  /// The height the graph and its legend are centred in (the tab body's); null: no centring, just 24 px under the top.
  final double? height;

  /// The panel holds the right edge: the graph fits the width left of it down to a readable [dockedMinScale] and pans inside it below
  /// that (never under the panel); the selected seat is scrolled into view.
  final bool fitAll;

  /// The tasks have been read: the ones in them when this turns true are not new, so they do not travel.
  final bool settled;
  final List<Seat> seats;
  final RigTopology? topology;

  /// The rig's tasks: the open ones (a closed task leaves no line).
  final List<QueueItem> queue;
  final void Function(Seat) onOpen;
  final void Function(Seat)? onMore;

  /// A task chip tapped: its details.
  final void Function(QueueItem)? onTask;

  /// A seat tapped, with its card's rect on screen: the floating panel. When set, a tap on the selected seat no longer opens it (the panel's Open does).
  final void Function(Seat, Rect)? onPeek;

  @override
  State<RigGraph> createState() => _RigGraphState();
}

class _RigGraphState extends State<RigGraph> {
  static const dockedMinScale = 0.8; // names ~9.6 px, detail ~8.8 px: the smallest the designer passes beside the panel
  static const minScale = 0.6; // a 5-column rig next to the sidebar fits at about 0.7; below 0.6 the text is too small and the graph pans
  String? _selected;
  String? _hover;
  final _scroll = ScrollController();
  RoutedGraph? _routed;
  double _scale = 1;
  double _viewW = 0;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Scrolls the selected seat into the visible width (after a layout that changed the scale or a pick).
  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final r = _selected == null ? null : _routed?.cards[_selected];
      if (!mounted || r == null || !_scroll.hasClients) return;
      final left = r.left * _scale, right = r.right * _scale;
      final at = _scroll.offset;
      if (left >= at && right <= at + _viewW) return;
      _scroll.animateTo((left - (_viewW - (right - left)) / 2).clamp(0.0, _scroll.position.maxScrollExtent),
          duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
    });
  }
  final _new = NewChips();

  String? get _focus => _hover ?? _selected;

  @override
  Widget build(BuildContext context) {
    return withFeed(activeFeedOf(context), (feed) => _buildWith(context, feed));
  }

  Widget _buildWith(BuildContext context, HostFeed? feed) {
    final model = GraphModel.build(widget.seats, widget.topology, widget.queue, waits: feed?.waits);
    final fresh = _new.take(model, widget.settled);
    // The room the page has (the window's height less the header, tabs and legend), for the pods and lanes to spread into.
    final room = (widget.height ?? 0) - 24 - 60; // for the pods and lanes to spread into: the height less the top gap and the legend
    // The drawing and the legend under it are one block, centred in the height given (24 px under the top at the least).
    return Padding(
        padding: const EdgeInsets.only(top: 24),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: max(0, (widget.height ?? 0) - 24)),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LayoutBuilder(builder: (context, box) {
        final routed = RigGraphRouter.route(model.pods.length, model.routerCards, model.routerWires, fillWidth: box.maxWidth, fillHeight: room);
        // Fit to the page's width, down to minScale (about 7 px text); below that the graph pans from the first pod.
        final scale = (box.maxWidth / routed.size.width).clamp(widget.fitAll ? dockedMinScale : minScale, 1.0);
        final h = routed.size.height * scale;
        if (widget.fitAll && (scale != _scale || box.maxWidth != _viewW)) _reveal();
        _routed = routed;
        _scale = scale;
        _viewW = box.maxWidth;
        // The docked bar has its own strip under the drawing (not over the pods' lower edge).
        final scrolls = widget.fitAll && routed.size.width * scale > box.maxWidth + 1;
        return SizedBox(
        height: h + (scrolls ? 14 : 0),
        child: ScrollbarTheme(
          // A thumb that reads on the ground (3:1 on the lightest dark surface too) and is thick enough to grab.
          data: ScrollbarThemeData(thumbColor: WidgetStatePropertyAll(Tokens.of(context).isDark ? const Color(0xFF7A7F87) : const Color(0xFF8A9099)), thickness: const WidgetStatePropertyAll(9), radius: const Radius.circular(4)),
          // The bar sits at the viewport's own bottom edge: a bottom inset (a simulated phone's home bar) must not lift it into the pods.
          child: MediaQuery.removePadding(context: context, removeBottom: true, child: Scrollbar(
        controller: _scroll,
        thumbVisibility: scrolls, // docked and wider than the room: the bar says it scrolls
        child: SingleChildScrollView(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: routed.size.width * scale,
            height: routed.size.height * scale,
            child: FittedBox(
              alignment: Alignment.topLeft,
              child: GraphCanvas(
            shown: scale,
            fresh: fresh,
            model: model,
            routed: routed,
            focus: _focus,
            selected: _selected,
            onHover: (id) => setState(() => _hover = id),
            onTap: (c) {
              final s = c.seat;
              if (_selected == c.id && s != null && widget.onPeek == null) {
                widget.onOpen(s);
              } else {
                setState(() => _selected = c.id);
                if (widget.fitAll) _reveal();
              }
            },
            onTapAt: widget.onPeek == null ? null : (c, r) => c.seat == null ? null : widget.onPeek!(c.seat!, r),
            onLongPress: widget.onMore == null ? null : (c) => widget.onMore!(c.seat!),
            onTask: widget.onTask,
          ),
            ),
          ),
        ),
        ))),
        );
      }),
      const SizedBox(height: 12),
      GraphWireLegend({for (final w in model.wires) w.kind}),
    ])));
  }
}

/// The graph itself, at its own size: pods, wires, chips and cards. [focus] is the seat whose wires show in
/// full (hovered or selected); [hideWires] leaves out the wires and their chips.
class GraphCanvas extends StatelessWidget {
  const GraphCanvas({
    super.key,
    required this.model,
    required this.routed,
    this.focus,
    this.selected,
    this.hideWires = false,
    this.shown = 1,
    this.fresh = const {},
    this.onHover,
    required this.onTap,
    this.onTapAt,
    this.onLongPress,
    this.onTask,
    this.showModel = true,
  });
  final void Function(QueueItem)? onTask;

  /// False on a phone: the card keeps its name, state, task and icon, so names never wrap.
  final bool showModel;
  final GraphModel model;
  final RoutedGraph routed;
  final String? focus;
  final String? selected;
  final bool hideWires;
  final double shown;

  /// The chips that travel along their wire as they appear ([NewChips]).
  final Set<String> fresh;
  final void Function(String? id)? onHover;
  final void Function(GraphCardData) onTap;

  /// A seat tapped, with where its card is on screen (the floating panel points at it).
  final void Function(GraphCardData, Rect)? onTapAt;
  final void Function(GraphCardData)? onLongPress;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return SizedBox(
      width: routed.size.width,
      height: routed.size.height,
      child: Stack(children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: CustomPaint(painter: GraphPainter(model, routed, focus, k, hideWires: hideWires, shown: shown)),
          ),
        ),
        if (!hideWires) Positioned.fill(child: IgnorePointer(child: RepaintBoundary(child: WireDots(model, routed, focus, k, shown: shown)))),
        for (final c in model.cards)
          Positioned.fromRect(
            rect: routed.cards[c.id]!,
            child: c.id == youId
                ? const YouCard()
                : RepaintBoundary(
                    child: MouseRegion(
                    onEnter: (_) => onHover?.call(c.id),
                    onExit: (_) => onHover?.call(null),
                    child: Builder(builder: (cardContext) => GraphSeatCard(
                      c,
                      selected: selected == c.id,
                      showModel: showModel,
                      onTap: () {
                        onTap(c);
                        final box = cardContext.findRenderObject();
                        if (onTapAt != null && box is RenderBox && box.attached) onTapAt!(c, box.localToGlobal(Offset.zero) & box.size);
                      },
                      onLongPress: c.seat == null || onLongPress == null ? null : () => onLongPress!(c),
                    )),
                  )),
          ),
        // Over the cards, so a chip leaving one is seen from its first frame.
        if (!hideWires)
          for (final w in model.wires)
            if (w.item != null && routed.wires[w.id] != null)
              ChipRide(
                key: ValueKey(chipKey(w)),
                wire: routed.wires[w.id]!,
                reverse: w.reverse,
                ride: fresh.contains(chipKey(w)),
                child: WireChip(w, dim: focus != null && w.from != focus && w.to != focus, oneLine: !routed.wires[w.id]!.tall, onTap: onTask == null ? null : () => onTask!(w.item!)),
              ),
      ]),
    );
  }
}

/// A chip's identity: the task and the seat it is with. A task handed to another seat is a new chip.
String chipKey(GraphWire w) => '${w.item!.id}>${w.item!.destinationSession}';

/// Which chips are new since the graph last built, so they travel once. What is there when the graph is first built, and what the first read
/// of the tasks brings, is the baseline: nothing travels on opening.
class NewChips {
  final _seen = <String>{};
  var _live = false;

  Set<String> take(GraphModel model, bool settled) {
    final keys = {for (final w in model.wires) if (w.item != null) chipKey(w)};
    final fresh = _live ? keys.difference(_seen) : <String>{};
    _seen.addAll(keys);
    if (settled) _live = true;
    return fresh;
  }
}

/// A task chip on its wire. When [ride] is set it first travels along the wire from the sender to where it rests (600 ms, once);
/// not with reduce motion or while the window is inactive.
class ChipRide extends StatefulWidget {
  const ChipRide({super.key, required this.wire, required this.reverse, required this.ride, required this.child});
  final RoutedWire wire;
  final bool reverse;
  final bool ride;
  final Widget child;

  @override
  State<ChipRide> createState() => _ChipRideState();
}

class _ChipRideState extends State<ChipRide> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 600));
  late final PathMetric _m = widget.wire.path().computeMetrics().first;
  var _stop = 0.0; // how far along the wire the chip rests
  var _started = false;

  @override
  void initState() {
    super.initState();
    var bd = double.infinity;
    for (var d = 0.0; d <= _m.length; d += 4) {
      final gap = (_m.getTangentForOffset(d)!.position - widget.wire.chipAt).distance;
      if (gap < bd) {
        bd = gap;
        _stop = d;
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (widget.ride && windowActive.value && !MediaQuery.disableAnimationsOf(context)) _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        child: widget.child,
        builder: (context, child) {
          final t = Curves.easeInOut.transform(_c.value);
          final at = !_c.isAnimating ? widget.wire.chipAt : _m.getTangentForOffset((widget.reverse ? _m.length : 0) + ((_stop) - (widget.reverse ? _m.length : 0)) * t)!.position;
          // Room for a label of two lines (the chip is centred on the wire, so one line sits where it did).
          return Positioned(left: at.dx - RigGraphRouter.chipBoxW / 2, top: at.dy - RigGraphRouter.chipBoxH / 2, width: RigGraphRouter.chipBoxW, height: RigGraphRouter.chipBoxH, child: Center(child: child));
        },
      );
}

/// The line a wire is drawn in.
({Color color, double width, bool dashed, bool dotted}) wireInk(Tokens k, WireKind kind) => switch (kind) {
      WireKind.flight => (color: toneColor(k, Tone.good), width: 2.5, dashed: false, dotted: false),
      WireKind.blocked => (color: Status.idle.color(k), // waiting: grey, like the board; a failed task has no wire
           width: 2.5, dashed: false, dotted: false),
      WireKind.blockedYou || WireKind.needsYou => (color: k.wait, width: 2.5, dashed: false, dotted: false),
      WireKind.next => (color: k.ink, width: 2, dashed: true, dotted: false),
      WireKind.spec => (color: k.muted.withValues(alpha: 0.55), width: 1.2, dashed: false, dotted: false),
      WireKind.observes => (color: k.muted.withValues(alpha: 0.35), width: 1.5, dashed: false, dotted: true),
    };

/// How strongly a wire is drawn: full, until a seat is pointed at; then that seat's wires stay full and the others fade.
double wireAlpha(String? focus, bool touches) => focus == null || touches ? 1.0 : 0.3;

/// The pods' frames and the wires. Repaints only when the graph, the focused seat or the theme changes.
class GraphPainter extends CustomPainter {
  GraphPainter(this.model, this.routed, this.focus, this.k, {this.hideWires = false, this.shown = 1});

  /// The scale the canvas is drawn at on the page: an arrowhead is 8 px on the page, so 8 / [shown] here.
  final double shown;
  final bool hideWires;
  final GraphModel model;
  final RoutedGraph routed;
  final String? focus;
  final Tokens k;

  /// The dashes of [path]: on a straight run each one covers [k*period, k*period + on] in the canvas's own x (or y), whichever way the wire
  /// goes and wherever it starts, so wires drawn over the same cells draw the same dashes. A corner is drawn solid.
  static Iterable<Path> dashes(Path path, double on, double off) sync* {
    final p = on + off;
    for (final PathMetric m in path.computeMetrics()) {
      double? start;
      var d = 0.0;
      while (d < m.length) {
        final t = m.getTangentForOffset(d)!;
        final v = t.vector, horizontal = v.dy.abs() < 0.01, vertical = v.dx.abs() < 0.01;
        bool inDash = true;
        var len = 0.5;
        if (horizontal || vertical) {
          final up = (horizontal ? v.dx : v.dy) > 0;
          // a hair along the run, so a boundary counts as the state after it
          final c = (horizontal ? t.position.dx : t.position.dy) + (up ? 1e-4 : -1e-4);
          final r = ((c % p) + p) % p;
          if (up) {
            inDash = r < on;
            len = inDash ? on - r : p - r;
          } else {
            inDash = r > 0 && r <= on;
            len = inDash ? r : (r > on ? r - on : p - on);
          }
        }
        if (inDash) {
          start ??= d;
        } else if (start != null) {
          yield m.extractPath(start, d);
          start = null;
        }
        d += max(len, 0.25);
      }
      if (start != null) yield m.extractPath(start, m.length);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    for (final (i, r) in routed.pods.indexed) {
      if (model.pods[i] == youId) continue;
      final seats = model.cards.where((c) => c.pod == i).length;
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(10)), Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = k.divider);
      _text(canvas, model.pods[i], Offset(r.left + 12, r.top + 8), TextStyle(fontFamily: fontText, fontSize: 12, fontWeight: FontWeight.w600, color: k.ink), r.width - 80);
      final n = '$seats seat${seats == 1 ? '' : 's'}';
      final tp = TextPainter(text: TextSpan(text: n, style: TextStyle(fontFamily: fontText, fontSize: 11, color: k.muted)), textDirection: TextDirection.ltr)..layout();
      tp.paint(canvas, Offset(r.right - 12 - tp.width, r.top + 9));
    }
    // Every wire at full strength, the live ones over the rest; with a seat pointed at or selected, its wires stay and the others fade.
    // A dotted or dashed piece two wires share (observes lanes) is drawn once: the dashes are at the canvas's own positions, so the same piece has the same bounds and is not stacked (alpha adds).
    final drawn = <Rect>{};
    void once(Canvas canvas, Path d, Paint paint) {
      final b = d.getBounds();
      if (drawn.add(Rect.fromLTRB((b.left * 2).roundToDouble() / 2, (b.top * 2).roundToDouble() / 2, (b.right * 2).roundToDouble() / 2, (b.bottom * 2).roundToDouble() / 2))) canvas.drawPath(d, paint);
    }

    final order = [...model.wires]..sort((a, b) => (a.live ? 1 : 0) - (b.live ? 1 : 0));
    for (final w in (hideWires ? const <GraphWire>[] : order)) {
      final r = routed.wires[w.id];
      if (r == null) continue;
      final ink = wireInk(k, w.kind);
      final touches = focus != null && (w.from == focus || w.to == focus);
      final alpha = wireAlpha(focus, touches);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = ink.width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = touches ? ink.color.withValues(alpha: 1) : ink.color.withValues(alpha: ink.color.a * alpha);
      final path = r.path();
      if (ink.dashed) {
        for (final d in dashes(path, 6, 4)) {
          canvas.drawPath(d, paint);
        }
      } else if (ink.dotted) {
        for (final d in dashes(path, 2, 3)) {
          once(canvas, d, paint);
        }
      } else {
        canvas.drawPath(path, paint);
      }
      for (final d in r.dots) {
        canvas.drawCircle(d, 2.5, Paint()..color = paint.color);
      }
      // The receiver's end: a filled 8 px arrowhead in the wire's colour, so direction reads on a still page.
      if (r.points.length >= 2) {
        final tip = r.points.last, from = r.points[r.points.length - 2];
        final d = (tip - from) / (tip - from).distance, n = Offset(-d.dy, d.dx), h = (ink.width >= 2 ? 8 : 6) / shown;
        canvas.drawPath(
            Path()
              ..moveTo(tip.dx, tip.dy)
              ..lineTo(tip.dx - d.dx * h + n.dx * h / 2, tip.dy - d.dy * h + n.dy * h / 2)
              ..lineTo(tip.dx - d.dx * h - n.dx * h / 2, tip.dy - d.dy * h - n.dy * h / 2)
              ..close(),
            Paint()..color = paint.color);
      }
    }
  }

  void _text(Canvas canvas, String s, Offset at, TextStyle style, double maxWidth) {
    final tp = TextPainter(text: TextSpan(text: s, style: style), textDirection: TextDirection.ltr, maxLines: 1, ellipsis: '…')..layout(maxWidth: maxWidth);
    tp.paint(canvas, at);
  }

  @override
  bool shouldRepaint(GraphPainter old) => old.model != model || old.routed != routed || old.focus != focus || old.k != k || old.hideWires != hideWires || old.shown != shown;
}

/// Dots running along the live wires (work in flight, a seat asking you), two to a wire, sender to receiver, 100 px a second. They stand
/// still at mid-wire under Reduce Motion or while the window is inactive; the ticker stops by itself when the tab is not shown.
class WireDots extends StatefulWidget {
  const WireDots(this.model, this.routed, this.focus, this.k, {super.key, this.shown = 1});
  final GraphModel model;
  final RoutedGraph routed;
  final String? focus;
  final Tokens k;
  final double shown;

  @override
  State<WireDots> createState() => _WireDotsState();
}

class _WireDotsState extends State<WireDots> with SingleTickerProviderStateMixin {
  static const speed = 100.0;
  late final Ticker _ticker;
  final _elapsed = ValueNotifier<double>(-1); // seconds; -1 while still
  var _runs = <_DotRun>[];

  @override
  void initState() {
    super.initState();
    // 30 steps a second, not every vsync: the dots move 3 px a step, and the whole canvas was redrawn 55 times a second for them.
    _ticker = createTicker((d) {
      final t = d.inMicroseconds / 1e6;
      if (_elapsed.value < 0 || t - _elapsed.value >= 1 / 30) _elapsed.value = t;
    });
    windowActive.addListener(_sync);
    _runs = _build();
  }

  List<_DotRun> _build() => [
        for (final w in widget.model.wires)
          if ((w.kind == WireKind.flight || w.kind == WireKind.needsYou) && widget.routed.wires[w.id] != null)
            for (final m in widget.routed.wires[w.id]!.path().computeMetrics().take(1))
              _DotRun(m, wireInk(widget.k, w.kind).color, w.reverse, widget.focus == null || w.from == widget.focus || w.to == widget.focus),
      ];

  void _sync() {
    // Nothing to run along (no work in flight, nobody asking): no ticker at all.
    final moves = _runs.isNotEmpty && animateStatusSpinners && windowActive.value && !MediaQuery.disableAnimationsOf(context);
    if (moves && !_ticker.isActive) _ticker.start();
    if (!moves && _ticker.isActive) _ticker.stop();
    if (!moves) _elapsed.value = -1;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(WireDots old) {
    super.didUpdateWidget(old);
    _runs = _build();
    _sync();
  }

  @override
  void dispose() {
    windowActive.removeListener(_sync);
    _ticker.dispose();
    _elapsed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _DotsPainter(_runs, _elapsed, widget.shown));
}

class _DotRun {
  _DotRun(this.metric, this.color, this.reverse, this.full);
  final PathMetric metric;
  final Color color;
  final bool reverse;
  final bool full;
}

class _DotsPainter extends CustomPainter {
  _DotsPainter(this.runs, this.elapsed, this.shown) : super(repaint: elapsed);
  final List<_DotRun> runs;
  final ValueNotifier<double> elapsed;
  final double shown;

  @override
  void paint(Canvas canvas, Size size) {
    final moving = elapsed.value >= 0;
    for (final r in runs) {
      final len = r.metric.length;
      if (len < 1) continue;
      final alpha = r.full ? 1.0 : 0.3;
      for (var i = 0; i < 2; i++) {
        var t = moving ? (elapsed.value * _WireDotsState.speed / len + i / 2) % 1 : 0.5;
        if (!moving && i == 1) break;
        if (r.reverse) t = 1 - t;
        final at = r.metric.getTangentForOffset(t * len)!.position;
        canvas.drawCircle(at, 9 / shown, Paint()..color = r.color.withValues(alpha: 0.2 * alpha));
        canvas.drawCircle(at, 5 / shown, Paint()..color = r.color.withValues(alpha: alpha));
      }
    }
  }

  @override
  bool shouldRepaint(_DotsPainter old) => old.runs != runs || old.shown != shown;
}

/// The task's chip on its wire: its short id in the Work colour of its state.
class WireChip extends StatelessWidget {
  const WireChip(this.wire, {super.key, this.dim = false, this.oneLine = false, this.onTap});
  final GraphWire wire;

  /// The router had no room for a second line here.
  final bool oneLine;
  final bool dim;

  /// Opens the task.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final q = wire.item!;
    final color = wire.kind == WireKind.needsYou ? k.wait : rowStatus(q, activeFeedOf(context)?.yours).color(k);
    final chip = Opacity(
      opacity: dim ? 0.35 : 1,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        constraints: const BoxConstraints(minHeight: 18, maxHeight: 32),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: k.fill, borderRadius: BorderRadius.circular(9), border: Border.all(color: color)),
        // The whole title when it fits; else two lines; else cut at a whole word with an ellipsis. Never mid-word.
        child: LayoutBuilder(builder: (context, box) {
          // The painter measures with the font the Text will draw in (the theme's), not the platform default.
          final style = DefaultTextStyle.of(context).style.merge(TextStyle(fontSize: 10, height: 1.15, color: wire.kind == WireKind.next ? k.ink : color));
          final more = wire.more > 0 ? ' +${wire.more}' : '';
          // Two lines only at the normal text size: the router reserves room for them, and a larger scale would clip the second.
          final lines = oneLine || MediaQuery.textScalerOf(context).scale(10) > 11.5 ? 1 : 2;
          final words = taskTitle(q).split(' ');
          for (var n = words.length; n > 0; n--) {
            final text = words.take(n).join(' ') + (n < words.length ? '…' : '') + more;
            final p = TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr, textScaler: MediaQuery.textScalerOf(context), maxLines: lines)..layout(maxWidth: box.hasBoundedWidth ? box.maxWidth : double.infinity);
            final fits = !p.didExceedMaxLines;
            p.dispose();
            if (fits) return Text(text, maxLines: lines, textAlign: TextAlign.center, style: style);
          }
          return const SizedBox.shrink();
        }),
      ),
    );
    if (onTap == null) return chip;
    return Semantics(
      button: true,
      onTap: onTap,
      label: 'Open task ${taskTitle(q)}, ${stateWord(q)}',
      excludeSemantics: true,
      child: MouseRegion(cursor: SystemMouseCursors.click, child: GestureDetector(onTap: onTap, behavior: HitTestBehavior.opaque, child: chip)),
    );
  }
}

/// A seat: its logo and name, its state and how long, and the task it is on (or "no work") with its summary.
class GraphSeatCard extends StatelessWidget {
  const GraphSeatCard(this.card, {super.key, required this.selected, required this.onTap, this.onLongPress, this.extra = const [], this.showModel = true});
  final GraphCardData card;
  final bool showModel;

  /// Rows under the task: a phone's list shows the card's wires there.
  final List<Widget> extra;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final seat = card.seat;
    final state = seat?.state ?? SeatState.stopped;
    // The same status as the seat's icon everywhere else: an open ask makes it Needs you even while its session is idle.
    final status = seat == null ? Status.of(state) : statusOf(seat, activeFeedOf(context));
    final asks = status == Status.needsYou;
    // A seat waiting on a shell is 'Shell' in shell blue (the app's own Working is for an agent that is). 
    final word = state == SeatState.shell ? 'Shell' : status.label;
    final task = card.task;
    final since = seat == null ? null : (asks ? seat.waitingSince : seat.lastActivityAt);
    final small = metaText(context, size: 11);
    // The seat's live status as on the work cards (one Status.wash): a faded fill of its colour and a 35% outline for working, shell and
    // failed; a seat that asks you is amber; idle stays plain; stopped is dimmed.
    final tinted = status == Status.working || status == Status.shell || status == Status.failed;
    final fill = asks ? k.waitFill : (tinted ? status.wash(k, k.fill, color: status.color(k)) : k.fill);
    final line0 = asks ? k.waitLine : (tinted ? Color.alphaBlend(status.color(k).withValues(alpha: 0.35), fill) : k.divider);
    Widget line(Widget w) => Padding(padding: const EdgeInsets.only(top: 2), child: w);
    return Semantics(
      button: true,
      selected: selected,
      onTap: onTap,
      label: '${card.logicalId}${seat?.isMain == true ? ', main agent' : ''}, $word, ${task == null ? 'no work' : '${taskTitle(task)}, ${stateWord(task)}'}',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(kRadius),
            border: Border.all(color: selected ? k.accent : line0, width: selected ? 2 : 1),
          ),
          child: Opacity(
            opacity: status == Status.stopped ? 0.6 : 1,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              if (seat?.isAgent ?? false) StatusIcon.agent(runtime: seat!.runtime, compact: true) else StatusShape(status, size: 10, semantics: false),
              const SizedBox(width: 6),
              Expanded(
                child: Row(children: [
                  Flexible(
                    child: Text(card.logicalId, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: fontText, fontSize: 12, fontWeight: FontWeight.w600, color: k.ink)),
                  ),
                  MainMarkOfSeat(seat),
                ]),
              ),
              const SizedBox(width: 6),
              StatusShape(status, size: 16, semantics: false),
            ]),
            // The state, which agent runs it, then the age: the end of the line gives way first.
            // The state, the model, then the age: each only whole (the age goes first, then the model), never cut mid-word.
            line(FitSpans(() {
              final stateSpan = TextSpan(text: word, style: TextStyle(color: status.color(k)));
              final model = seat == null || !showModel ? null : seatAgentLine(seat);
              final withEffort = seat == null || !showModel ? null : seatAgentLine(seat, effort: true);
              final age = since != null && ago(since).isNotEmpty ? ago(since) : null;
              return [
                if (withEffort != model && age != null) [stateSpan, TextSpan(text: '  $withEffort · $age')],
                if (model != null && age != null) [stateSpan, TextSpan(text: '  $model · $age')],
                if (withEffort != model) [stateSpan, TextSpan(text: '  $withEffort')],
                if (model != null) [stateSpan, TextSpan(text: '  $model')],
                if (model == null && age != null) [stateSpan, TextSpan(text: ' · $age')],
                [stateSpan],
              ];
            }(), style: small)),
            line(Text(task == null ? 'no work' : task.summary, maxLines: 1, overflow: TextOverflow.ellipsis, style: small)),
            ...extra,
          ]),
          ),
        ),
      ),
    );
  }
}

/// The person at the end of a needs-you wire.
class YouCard extends StatelessWidget {
  const YouCard({super.key});
  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return Container(
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(22), border: Border.all(color: k.waitLine)),
      child: Row(children: [
        const StatusShape(Status.needsYou, size: 14),
        const SizedBox(width: 8),
        Text('you', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: k.wait)),
      ]),
    );
  }
}

/// Names the kinds of wire on the graph, in plain words (only those that are there).
class GraphWireLegend extends StatelessWidget {
  const GraphWireLegend(this.kinds, {super.key});
  final Set<WireKind> kinds;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    Widget item(WireKind kind, String label) {
      final ink = wireInk(k, kind);
      return Row(mainAxisSize: MainAxisSize.min, children: [
        CustomPaint(size: const Size(32, 8), painter: WireSample(ink.color, ink.width, ink.dashed, ink.dotted)),
        const SizedBox(width: 8),
        Flexible(child: Text(label, overflow: TextOverflow.ellipsis, style: metaText(context, size: 12))),
      ]);
    }

    return Wrap(spacing: 20, runSpacing: 8, children: [
      if (kinds.contains(WireKind.flight)) item(WireKind.flight, 'Handed over now'),
      if (kinds.contains(WireKind.needsYou) || kinds.contains(WireKind.blockedYou)) item(WireKind.needsYou, 'Waiting for you'),
      if (kinds.contains(WireKind.blocked)) item(WireKind.blocked, 'Waits for another agent'),
      if (kinds.contains(WireKind.spec)) item(WireKind.spec, 'Gives work to'),
      if (kinds.contains(WireKind.next)) item(WireKind.next, 'Next step'),
      if (kinds.contains(WireKind.observes)) item(WireKind.observes, 'Watches'),
    ]);
  }
}

class WireSample extends CustomPainter {
  WireSample(this.color, this.width, this.dashed, this.dotted);
  final Color color;
  final double width;
  final bool dashed;
  final bool dotted;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = color;
    final path = Path()
      ..moveTo(0, size.height / 2)
      ..lineTo(size.width, size.height / 2);
    if (dashed || dotted) {
      for (final d in GraphPainter.dashes(path, dashed ? 6 : 2, dashed ? 4 : 3)) {
        canvas.drawPath(d, p);
      }
    } else {
      canvas.drawPath(path, p);
    }
  }

  @override
  bool shouldRepaint(WireSample old) => old.color != color;
}
