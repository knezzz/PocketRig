import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../models.dart';
import '../theme.dart';
import 'graph_hint.dart';
import 'graph_model.dart';
import 'graph_router.dart';
import 'rig_graph.dart';

/// The rig's graph on a phone: a List (the default: the seats by pod, each with its wires) or the Graph (pan, pinch, a minimap, a
/// double tap to fit; a tap selects a seat and a panel under it shows the seat, with Open agent and Hide wires).
class RigGraphPhone extends StatefulWidget {
  const RigGraphPhone({super.key, required this.seats, required this.topology, required this.queue, required this.onOpen, this.onMore, this.onTask, this.onPeek, this.settled = true});

  /// The tasks have been read ([RigGraph.settled]).
  final bool settled;
  final List<Seat> seats;
  final RigTopology? topology;
  final List<QueueItem> queue;
  final void Function(Seat) onOpen;
  /// A seat tapped: the bottom sheet with its output (or its request).
  final void Function(Seat)? onPeek;
  final void Function(Seat)? onMore;
  final void Function(QueueItem)? onTask;

  @override
  State<RigGraphPhone> createState() => _RigGraphPhoneState();
}

String _seats(int n) => n == 1 ? '1 seat' : '$n seats';

class _RigGraphPhoneState extends State<RigGraphPhone> {
  bool _graph = false;
  String? _selected;
  bool _hide = false;
  final _new = NewChips();
  final _tc = TransformationController();
  Size _view = Size.zero;
  Size _canvas = Size.zero;
  double _tp = 0; // the top of what is drawn, in canvas units ([_top])
  bool _fitted = false;
  bool _touched = false;

  /// The graph is being panned or zoomed (and for a second after): the minimap shows only then, so it never sits over content at rest.
  bool _moving = false;
  Timer? _fade;
  int? _openedOn;

  /// Null until it is known whether the hint was ever shown; it shows once ever.
  bool? _hintSeen;
  bool _hintMarked = false;

  /// The hint is on screen: from the first Graph view of its showing until the person leaves Graph for List.
  bool _hintOpen = false;

  @override
  void initState() {
    super.initState();
    graphHintSeen().then((seen) {
      if (mounted) setState(() => _hintSeen = seen);
    });
  }

  @override
  void dispose() {
    _fade?.cancel();
    _tc.dispose();
    super.dispose();
  }

  /// The scale and offset that show the whole graph in the view.
  void _fit() {
    if (_view.isEmpty || _canvas.isEmpty) return;
    final h = _canvas.height - _tp; // what is drawn, from its top
    final scale = min(_view.width / _canvas.width, _view.height / h).clamp(0.2, 1.0);
    final dx = (_view.width - _canvas.width * scale) / 2, dy = (_view.height - h * scale) / 2 - _tp * scale;
    _tc.value = Matrix4.identity()
      ..translateByDouble(dx, dy, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  /// Opens at a readable size (scale 1: the cards' 11 px text) with the pod that needs you, or the selected seat's, at the top left;
  /// the whole graph when it is no bigger than the view.
  void _open(GraphModel model, RoutedGraph routed) {
    if (_view.isEmpty) return;
    if (routed.size.width <= _view.width && routed.size.height - _tp <= _view.height) return _fit();
    final r = routed.pods[_target(model)];
    // The pod 12 px from the left; moved left, to 2 px at most, so the chips of the live wires leaving it are not cut at the right.
    var dx = 12 - r.left;
    for (final w in model.wires) {
      final w2 = routed.wires[w.id];
      if (w.live && w2 != null && routed.cards[w.from] != null && r.contains(routed.cards[w.from]!.center)) {
        dx = min(dx, _view.width - 6 - (w2.chipAt.dx + RigGraphRouter.chipW / 2));
      }
    }
    dx = max(dx, 2 - r.left).clamp(_view.width - routed.size.width - 120, 120.0);
    _tc.value = Matrix4.identity()..translateByDouble(dx, 2 - _top(routed, model), 0, 1);
  }

  /// The pod to open on: the selected seat's, else the first one with a task waiting on you, else a seat whose state says it needs you, else the first.
  int _target(GraphModel model) {
    final selected = _selected == null ? null : model.byId[_selected];
    // A task waiting on you (a queue row to you) first; a seat only marked as needing you after it.
    final asks = {for (final w in model.wires) if (w.kind == WireKind.needsYou && w.item != null) w.from};
    final asking = model.cards.where((c) => asks.contains(c.id)).firstOrNull ??
        model.cards.where((c) => c.id != youId && c.seat?.state == SeatState.needsYou).firstOrNull;
    final pod = (selected ?? asking ?? model.cards.firstOrNull)?.pod ?? 0;
    return pod.clamp(0, model.pods.length - 1);
  }

  /// Where the view starts: the pods' top. A lane above them (a wire to you, say) is scrolled to, so the gap under List | Graph is short.
  double _top(RoutedGraph routed, [GraphModel? model]) => routed.pods.map((r) => r.top).reduce(min);

  @override
  Widget build(BuildContext context) {
    final model = GraphModel.build(widget.seats, widget.topology, widget.queue);
    final fresh = _new.take(model, widget.settled);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Switch(graph: _graph, onChanged: (g) => setState(() {
        _graph = g;
        if (!g) _hintOpen = false;
      })),
      const SizedBox(height: 16),
      if (_graph) _graphView(model, fresh) else _list(model),
    ]);
  }

  Widget _list(GraphModel model) {
    final k = Tokens.of(context);
    final byId = model.byId;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = 0; i < model.pods.length; i++)
        if (model.pods[i] != youId) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 4, 0, 10),
            child: Row(children: [
              Expanded(child: Text(model.pods[i], style: TextStyle(fontFamily: fontMono, fontSize: 13, fontWeight: FontWeight.w600, color: k.ink))),
              Text(_seats(model.cards.where((c) => c.pod == i).length), style: TextStyle(fontFamily: fontMono, fontSize: 12, color: k.muted)),
            ]),
          ),
          for (final c in model.cards.where((c) => c.pod == i))
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: GraphSeatCard(
                c,
                selected: false,
                onTap: () => c.seat == null ? null : widget.onOpen(c.seat!),
                onLongPress: c.seat == null || widget.onMore == null ? null : () => widget.onMore!(c.seat!),
                extra: [
                  for (final w in model.wires.where((w) => w.from == c.id))
                    if (byId[w.to] != null) GraphWireRow(w, byId[w.to]!),
                ],
              ),
            ),
          const SizedBox(height: 8),
        ],
    ]);
  }

  Widget _graphView(GraphModel model, Set<String> fresh) {
    final routed = RigGraphRouter.route(model.pods.length, model.routerCards, model.routerWires);
    _canvas = routed.size;
    _tp = _top(routed, model);
    final byId = model.byId;
    final sel = _selected == null ? null : byId[_selected];
    if (_hintSeen == false && !_hintMarked && sel == null) {
      _hintMarked = true;
      _hintOpen = true;
      markGraphHintSeen();
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: (routed.size.height - _top(routed, model) + 4).clamp(200.0, max(200.0, MediaQuery.sizeOf(context).height - 300)),
        child: LayoutBuilder(builder: (context, box) {
          _view = Size(box.maxWidth, box.maxHeight);
          // Opens once, and again when the pod to open on changes (the tasks arrive after the seats) until the person has touched it.
          final target = _target(model);
          if (!_fitted || (!_touched && target != _openedOn)) {
            _fitted = true;
            _openedOn = target;
            WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _open(model, routed) : null);
          }
          return ClipRect(
            child: Stack(children: [
              GestureDetector(
                onDoubleTap: () => setState(_fit),
                child: InteractiveViewer(
                  transformationController: _tc,
                  onInteractionStart: (_) {
                    _touched = true;
                    _fade?.cancel();
                    if (!_moving) setState(() => _moving = true);
                  },
                  onInteractionEnd: (_) {
                    _fade?.cancel();
                    _fade = Timer(const Duration(seconds: 1), () => mounted ? setState(() => _moving = false) : null);
                  },
                  constrained: false,
                  minScale: 0.2,
                  maxScale: 2.5,
                  boundaryMargin: const EdgeInsets.all(120),
                  child: GraphCanvas(
                    model: model,
                    routed: routed,
                    focus: _selected,
                    selected: _selected,
                    hideWires: _hide,
                    fresh: fresh,
                    onTap: (c) {
                      setState(() {
                        _touched = true;
                        _selected = c.id;
                      });
                      if (c.seat != null) widget.onPeek?.call(c.seat!);
                    },
                    onLongPress: widget.onMore == null ? null : (c) => widget.onMore!(c.seat!),
                    onTask: widget.onTask,
                  ),
                ),
              ),
              Positioned(
                  right: 8,
                  bottom: 8,
                  child: IgnorePointer(
                      child: AnimatedOpacity(
                          opacity: _moving ? 1 : 0, duration: const Duration(milliseconds: 250), child: GraphMinimap(routed: routed, controller: _tc, view: _view)))),
            ]),
          );
        }),
      ),
      const SizedBox(height: 12),
      if (sel == null)
        if (_hintSeen == false && _hintOpen)
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(kRadius), border: Border.all(color: Tokens.of(context).divider)),
          child: Text('Tap a seat: it is selected and shows here with its wires. Drag to pan, pinch to zoom, double-tap fits it all.',
              style: TextStyle(fontFamily: fontMono, fontSize: 12, color: Tokens.of(context).muted)),
        ) else const SizedBox.shrink()
      else ...[
        SizedBox(
          height: 112,
          child: GraphSeatCard(sel, selected: false, onTap: () => sel.seat == null ? null : widget.onOpen(sel.seat!)),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: FilledButton(onPressed: sel.seat == null ? null : () => widget.onOpen(sel.seat!), child: const Text('Open agent')),
          ),
          const SizedBox(width: 8),
          OutlinedButton(onPressed: () => setState(() => _hide = !_hide), child: Text(_hide ? 'Show wires' : 'Hide wires')),
        ]),
      ],
    ]);
  }
}

/// List | Graph.
class _Switch extends StatelessWidget {
  const _Switch({required this.graph, required this.onChanged});
  final bool graph;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    Widget half(String label, bool on, VoidCallback tap) => Expanded(
          child: Semantics(
            button: true,
            selected: on,
            onTap: tap,
            label: label,
            excludeSemantics: true,
            child: GestureDetector(
              onTap: tap,
              behavior: HitTestBehavior.opaque,
              child: Container(
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: on ? k.selected : null, borderRadius: BorderRadius.circular(kRadius), border: on ? Border.all(color: k.divider) : null),
                child: Text(label, style: TextStyle(fontFamily: fontMono, fontSize: 13, color: on ? k.ink : k.muted)),
              ),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: k.fill, borderRadius: BorderRadius.circular(kRadius + 2)),
      child: Row(children: [half('List', !graph, () => onChanged(false)), half('Graph', graph, () => onChanged(true))]),
    );
  }
}

/// A wire of a card in the phone's list: its line, the seat it goes to, its task and what it is.
class GraphWireRow extends StatelessWidget {
  const GraphWireRow(this.wire, this.to, {super.key});
  final GraphWire wire;
  final GraphCardData to;

  static String kindWord(WireKind k) => switch (k) {
        WireKind.flight => 'in flight',
        WireKind.blocked => 'waiting',
        WireKind.blockedYou => 'waiting for you',
        WireKind.needsYou => 'needs you',
        WireKind.next => 'next hop',
        WireKind.spec => 'delegates to',
        WireKind.observes => 'watches',
      };

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final ink = wireInk(k, wire.kind);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 4), child: CustomPaint(size: const Size(28, 6), painter: WireSample(ink.color, ink.width, ink.dashed, ink.dotted))),
        const SizedBox(width: 8),
        // The seat, then what the wire is; when the two do not fit on a line the label goes on a line of its own.
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => Wrap(spacing: 8, children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: box.maxWidth),
                child: Text(to.logicalId, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: fontMono, fontSize: 11, color: k.ink)),
              ),
              Text([if (wire.item != null) shortTaskId(wire.item!.id), kindWord(wire.kind)].join(' · '),
                  style: TextStyle(fontFamily: fontMono, fontSize: 11, color: k.muted)),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// The whole graph as small boxes, and the part of it in view.
class GraphMinimap extends StatelessWidget {
  const GraphMinimap({super.key, required this.routed, required this.controller, required this.view});
  final RoutedGraph routed;
  final TransformationController controller;
  final Size view;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    // About a quarter of the graph's size, at most 140 wide.
    final f = min(0.25, 140 / routed.size.width);
    final w = routed.size.width * f, h = max(20.0, routed.size.height * f);
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final m = controller.value, scale = m.getMaxScaleOnAxis();
        final vis = Rect.fromLTWH(-m.getTranslation().x / scale, -m.getTranslation().y / scale, view.width / scale, view.height / scale);
        // Everything in view: nothing to find, so no map.
        final pods = routed.pods.reduce((a, b) => a.expandToInclude(b));
        if (vis.contains(pods.topLeft) && vis.contains(pods.bottomRight)) return const SizedBox.shrink();
        return Container(
          width: w + 8,
          height: h + 8,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(color: k.fill.withValues(alpha: 0.9), borderRadius: BorderRadius.circular(6), border: Border.all(color: k.divider)),
          child: CustomPaint(
              painter: _MiniPainter([for (final r in routed.cards.values) Rect.fromLTRB(r.left * f, r.top * f, r.right * f, r.bottom * f)],
                  Rect.fromLTRB(vis.left * f, vis.top * f, vis.right * f, vis.bottom * f), k.faint, k.accent)),
        );
      },
    );
  }
}

class _MiniPainter extends CustomPainter {
  _MiniPainter(this.cards, this.view, this.card, this.accent);
  final List<Rect> cards;
  final Rect view;
  final Color card;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    for (final r in cards) {
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(1.5)), Paint()..color = card);
    }
    canvas.drawRect(
        view,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = accent);
  }

  @override
  bool shouldRepaint(_MiniPainter old) => old.view != view || old.cards != cards;
}
