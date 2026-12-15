import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';

import '../../models.dart';
import '../common.dart' show ago;
import '../kit.dart' show Tone, statusTone, toneColor, labelFor;
import '../status_shape.dart';
import '../theme.dart';
import 'graph_model.dart';
import 'graph_router.dart';

/// The rig's graph: pods as framed columns, a card per seat with the task it is on, and right-angle wires between them in the
/// colour of what they carry (see [WireKind]). A tap selects a seat: its wires go to full strength and the rest fade, its observes
/// wires show; a tap on the selected seat opens it.
class RigGraph extends StatefulWidget {
  const RigGraph({super.key, required this.seats, required this.topology, required this.queue, required this.onOpen, this.onMore});
  final List<Seat> seats;
  final RigTopology? topology;

  /// The rig's tasks: open ones, and the recently done for the past hops.
  final List<QueueItem> queue;
  final void Function(Seat) onOpen;
  final void Function(Seat)? onMore;

  @override
  State<RigGraph> createState() => _RigGraphState();
}

class _RigGraphState extends State<RigGraph> {
  static const minScale = 0.75;
  String? _selected;
  String? _hover;

  String? get _focus => _hover ?? _selected;

  @override
  Widget build(BuildContext context) {
    final model = GraphModel.build(widget.seats, widget.topology, widget.queue);
    final routed = RigGraphRouter.route(model.pods.length, model.routerCards, model.routerWires);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LayoutBuilder(builder: (context, box) {
        // Fit to the page's width, down to minScale (about 9 px text); below that the graph pans from the first pod.
        final scale = (box.maxWidth / routed.size.width).clamp(minScale, 1.0);
        return Scrollbar(
        thumbVisibility: false,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: routed.size.width * scale,
            height: routed.size.height * scale,
            child: FittedBox(
              alignment: Alignment.topLeft,
              child: GraphCanvas(
            shown: scale,
            model: model,
            routed: routed,
            focus: _focus,
            selected: _selected,
            onHover: (id) => setState(() => _hover = id),
            onTap: (c) {
              final s = c.seat;
              if (_selected == c.id && s != null) {
                widget.onOpen(s);
              } else {
                setState(() => _selected = c.id);
              }
            },
            onLongPress: widget.onMore == null ? null : (c) => widget.onMore!(c.seat!),
          ),
            ),
          ),
        ),
        );
      }),
      const SizedBox(height: 12),
      const GraphWireLegend(),
    ]);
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
    this.onHover,
    required this.onTap,
    this.onLongPress,
  });
  final GraphModel model;
  final RoutedGraph routed;
  final String? focus;
  final String? selected;
  final bool hideWires;
  final double shown;
  final void Function(String? id)? onHover;
  final void Function(GraphCardData) onTap;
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
        if (!hideWires)
          for (final w in model.wires)
            if (w.item != null && w.shownFor(focus) && routed.wires[w.id] != null)
              Positioned(
                left: routed.wires[w.id]!.chipAt.dx - RigGraphRouter.chipW / 2,
                top: routed.wires[w.id]!.chipAt.dy - 10,
                width: RigGraphRouter.chipW,
                height: RigGraphRouter.chipH,
                child: Center(child: WireChip(w, dim: focus != null && w.from != focus && w.to != focus)),
              ),
        for (final c in model.cards)
          Positioned.fromRect(
            rect: routed.cards[c.id]!,
            child: c.id == youId
                ? const YouCard()
                : RepaintBoundary(
                    child: MouseRegion(
                    onEnter: (_) => onHover?.call(c.id),
                    onExit: (_) => onHover?.call(null),
                    child: GraphSeatCard(
                      c,
                      selected: selected == c.id,
                      onTap: () => onTap(c),
                      onLongPress: c.seat == null || onLongPress == null ? null : () => onLongPress!(c),
                    ),
                  )),
          ),
      ]),
    );
  }
}

/// The line a wire is drawn in.
({Color color, double width, bool dashed, bool dotted}) wireInk(Tokens k, WireKind kind) => switch (kind) {
      WireKind.flight => (color: toneColor(k, Tone.good), width: 2, dashed: false, dotted: false),
      WireKind.blocked => (color: k.removed, width: 2, dashed: false, dotted: false),
      WireKind.needsYou => (color: k.wait, width: 2, dashed: false, dotted: false),
      WireKind.next => (color: k.ink, width: 2, dashed: true, dotted: false),
      WireKind.past => (color: k.faint, width: 3, dashed: false, dotted: false),
      WireKind.spec => (color: k.faint, width: 1, dashed: false, dotted: false),
      WireKind.observes => (color: k.faint, width: 1, dashed: false, dotted: true),
    };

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

  static Iterable<Path> dashes(Path path, double on, double off) sync* {
    for (final PathMetric m in path.computeMetrics()) {
      var d = 0.0;
      while (d < m.length) {
        yield m.extractPath(d, (d + on).clamp(0, m.length));
        d += on + off;
      }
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
      _text(canvas, model.pods[i], Offset(r.left + 12, r.top + 8), TextStyle(fontFamily: fontMono, fontSize: 12, fontWeight: FontWeight.w600, color: k.ink), r.width - 80);
      final n = '$seats seat${seats == 1 ? '' : 's'}';
      final tp = TextPainter(text: TextSpan(text: n, style: TextStyle(fontFamily: fontMono, fontSize: 11, color: k.muted)), textDirection: TextDirection.ltr)..layout();
      tp.paint(canvas, Offset(r.right - 12 - tp.width, r.top + 9));
    }
    // Spec, past and observes underneath, then the live wires. Only the live ones are drawn unless a seat is hovered or selected,
    // and then that seat's too.
    final order = [...model.wires.where((w) => w.shownFor(focus))]..sort((a, b) => (a.live ? 1 : 0) - (b.live ? 1 : 0));
    for (final w in (hideWires ? const <GraphWire>[] : order)) {
      final r = routed.wires[w.id];
      if (r == null) continue;
      final ink = wireInk(k, w.kind);
      final touches = focus != null && (w.from == focus || w.to == focus);
      final alpha = focus != null && !touches ? 0.25 : 1.0;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = ink.width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = ink.color.withValues(alpha: ink.color.a * alpha);
      final path = r.path();
      if (ink.dashed) {
        for (final d in dashes(path, 6, 4)) {
          canvas.drawPath(d, paint);
        }
      } else if (ink.dotted) {
        for (final d in dashes(path, 2, 3)) {
          canvas.drawPath(d, paint);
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
        final d = (tip - from) / (tip - from).distance, n = Offset(-d.dy, d.dx), h = 8 / shown;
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

/// The task's chip on its wire: its short id in the Work colour of its state.
class WireChip extends StatelessWidget {
  const WireChip(this.wire, {super.key, this.dim = false});
  final GraphWire wire;
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final q = wire.item!;
    final color = wire.kind == WireKind.needsYou ? k.wait : toneColor(k, statusTone(q.state));
    return Opacity(
      opacity: dim ? 0.35 : 1,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        height: 18,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: k.fill, borderRadius: BorderRadius.circular(9), border: Border.all(color: color)),
        child: FittedBox(fit: BoxFit.scaleDown, child: Text(
          shortTaskId(q.id) + (wire.more > 0 ? ' +${wire.more}' : ''),
          style: TextStyle(fontFamily: fontMono, fontSize: 10, color: wire.kind == WireKind.next ? k.ink : color),
        )),
      ),
    );
  }
}

/// A seat: its logo and name, its state and how long, and the task it is on (or "no work") with its summary.
class GraphSeatCard extends StatelessWidget {
  const GraphSeatCard(this.card, {super.key, required this.selected, required this.onTap, this.onLongPress, this.extra = const []});
  final GraphCardData card;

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
    final asks = state == SeatState.needsYou;
    // A seat waiting on a shell is 'Shell' in shell blue (the app's own Working is for an agent that is). 
    final word = state == SeatState.shell ? 'Shell' : labelFor(state);
    final task = card.task;
    final since = seat == null ? null : (asks ? seat.waitingSince : seat.lastActivityAt);
    final mono = TextStyle(fontFamily: fontMono, fontSize: 11, color: k.muted);
    Widget line(Widget w) => Padding(padding: const EdgeInsets.only(top: 2), child: w);
    return Semantics(
      button: true,
      selected: selected,
      onTap: onTap,
      label: '${card.logicalId}, $word, ${task == null ? 'no work' : '${shortTaskId(task.id)} ${task.state}'}',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
          decoration: BoxDecoration(
            color: asks ? k.waitFill : k.fill,
            borderRadius: BorderRadius.circular(kRadius),
            border: Border.all(color: selected ? k.accent : (asks ? k.waitLine : k.divider), width: selected ? 2 : 1),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              if (seat?.isAgent ?? false) StatusIcon.agent(runtime: seat!.runtime, compact: true) else StatusShape(Status.of(state), size: 10, semantics: false),
              const SizedBox(width: 6),
              Expanded(
                child: Text(card.logicalId, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: fontMono, fontSize: 12, fontWeight: FontWeight.w600, color: k.ink)),
              ),
            ]),
            line(Text([word, if (since != null && ago(since).isNotEmpty) ago(since)].join(' · '),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: mono.copyWith(color: Status.of(state).textColor(k)))),
            if (task == null)
              line(Text('no work', style: mono))
            else ...[
              line(Row(children: [
                Flexible(
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: shortTaskId(task.id), style: TextStyle(fontWeight: FontWeight.w600, color: k.ink)),
                      TextSpan(text: ' ${task.state.replaceAll('-', ' ')}', style: TextStyle(color: toneColor(k, statusTone(task.state)))),
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: mono,
                  ),
                ),
              ])),
              line(Text(task.summary, maxLines: 1, overflow: TextOverflow.ellipsis, style: mono)),
            ],
            ...extra,
          ]),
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
        Text('you', style: TextStyle(fontFamily: fontMono, fontSize: 12, fontWeight: FontWeight.w600, color: k.wait)),
      ]),
    );
  }
}

/// Names every kind of wire.
class GraphWireLegend extends StatelessWidget {
  const GraphWireLegend({super.key});

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    Widget item(WireKind kind, String label) {
      final ink = wireInk(k, kind);
      return Row(mainAxisSize: MainAxisSize.min, children: [
        CustomPaint(size: const Size(32, 8), painter: WireSample(ink.color, ink.width, ink.dashed, ink.dotted)),
        const SizedBox(width: 8),
        Flexible(child: Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: fontMono, fontSize: 11, color: k.muted))),
      ]);
    }

    return Wrap(spacing: 20, runSpacing: 8, children: [
      item(WireKind.flight, 'in flight (red when blocked or failed)'),
      item(WireKind.needsYou, 'needs you'),
      item(WireKind.spec, 'delegates to (shown for the seat you point at)'),
      item(WireKind.next, 'next hop'),
      item(WireKind.past, 'past hop (the same)'),
      item(WireKind.observes, 'observes (the same)'),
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
