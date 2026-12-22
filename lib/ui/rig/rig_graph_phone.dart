import 'package:flutter/material.dart';

import '../../data/fleet.dart' show HostFeed;
import '../../models.dart';
import '../questions_tab.dart' show activeFeedOf, statusOf, withFeed;
import '../status_shape.dart' show Status;
import '../kit.dart' show Segmented;
import '../theme.dart';
import 'graph_model.dart';
import 'graph_router.dart';
import 'rig_graph.dart';

/// The rig's graph on a phone: the same [GraphCanvas] as the Mac, fitted to the screen when it opens, pinch to zoom and drag to move,
/// a 44 px Fit button, a tap on a seat opens its panel as a sheet ([onPeek]). A Graph | List switch above keeps the seat cards
/// ([RigGraphPhone]) one tap away for a team too big to read here. Seat cards carry no model name, so names never wrap.
class PhoneGraph extends StatefulWidget {
  const PhoneGraph({super.key, required this.seats, required this.topology, required this.queue, required this.onOpen, required this.onPeek, this.onMore, this.onTask, this.height});
  final List<Seat> seats;
  final RigTopology? topology;
  final List<QueueItem> queue;
  final void Function(Seat) onOpen;
  final void Function(Seat, Rect?) onPeek;
  final void Function(Seat)? onMore;
  final void Function(QueueItem)? onTask;

  /// The room the tab's body has: the canvas takes most of it, never less than [minCanvas].
  final double? height;
  static const minCanvas = 320.0;

  @override
  State<PhoneGraph> createState() => _PhoneGraphState();
}

class _PhoneGraphState extends State<PhoneGraph> {
  bool _list = false;
  String? _selected;
  final _view = TransformationController();
  Size? _fittedFor; // the canvas and viewport the matrix was last fitted to
  final _new = NewChips();

  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }

  /// The graph in the viewport. [all]: the whole of it (the Fit button, an overview). Otherwise at [readable] zoom, [focus] (the seat
  /// that needs you, else the main agent) in the middle, kept inside the canvas.
  Matrix4 _fit(Size canvas, Size port, {bool all = false, Rect? focus}) {
    final whole = (port.width / canvas.width).clamp(0.05, 1.0).toDouble();
    final byHeight = canvas.height * whole <= port.height ? whole : port.height / canvas.height;
    final scale = all ? byHeight : readable;
    double place(double size, double view, double mid) {
      if (size * scale <= view) return (view - size * scale) / 2;
      return (view / 2 - mid * scale).clamp(view - size * scale - 8, 8).toDouble();
    }
    final c = focus?.center ?? Offset.zero;
    return Matrix4.identity()
      ..translateByDouble(place(canvas.width, port.width, c.dx), place(canvas.height, port.height, c.dy), 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  /// Seat names are 12 px on the canvas: 13 px and over on screen.
  static const readable = 1.1;

  /// The card to open on: the first seat that needs you, else the main agent, else the first.
  Rect? _focusOf(GraphModel model, RoutedGraph routed, HostFeed? feed) {
    GraphCardData? pick(bool Function(GraphCardData) f) => model.cards.where(f).firstOrNull;
    final c = pick((c) => c.seat != null && statusOf(c.seat!, feed) == Status.needsYou) ?? pick((c) => c.seat?.isMain ?? false) ?? model.cards.firstOrNull;
    return c == null ? null : routed.cards[c.id];
  }

  @override
  Widget build(BuildContext context) => withFeed(activeFeedOf(context), (feed) => _buildWith(context, feed));

  Widget _buildWith(BuildContext context, HostFeed? feed) {
    final k = Tokens.of(context);
    final switcher = Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Segmented<bool>(
        values: const [false, true],
        labels: const ['Graph', 'List'],
        selected: _list,
        onChanged: (v) => setState(() => _list = v),
        semanticLabel: 'Graph view',
      ),
    );
    if (_list) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        switcher,
        RigGraphPhone(seats: widget.seats, topology: widget.topology, queue: widget.queue, onOpen: widget.onOpen, onMore: widget.onMore),
      ]);
    }
    final model = GraphModel.build(widget.seats, widget.topology, widget.queue, waits: feed?.waits);
    final fresh = _new.take(model, true);
    final room = ((widget.height ?? 0) - 140).clamp(PhoneGraph.minCanvas, 640.0).toDouble();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      switcher,
      LayoutBuilder(builder: (context, box) {
        final routed = RigGraphRouter.route(model.pods.length, model.routerCards, model.routerWires, fillWidth: box.maxWidth, fillHeight: room);
        final port = Size(box.maxWidth, room);
        if (_fittedFor != routed.size) {
          _fittedFor = routed.size;
          _view.value = _fit(routed.size, port, focus: _focusOf(model, routed, feed));
        }
        return SizedBox(
          height: room,
          child: ClipRect(
            child: Stack(children: [
              Positioned.fill(
                child: ColoredBox(
                  color: k.fill,
                  child: InteractiveViewer(
                    transformationController: _view,
                    constrained: false,
                    minScale: 0.1,
                    maxScale: 3,
                    boundaryMargin: const EdgeInsets.all(200),
                    child: GraphCanvas(
                      shown: 1,
                      fresh: fresh,
                      model: model,
                      routed: routed,
                      focus: _selected,
                      selected: _selected,
                      onTap: (c) => setState(() => _selected = c.id),
                      onTapAt: (c, r) => c.seat == null ? null : widget.onPeek(c.seat!, r),
                      onLongPress: widget.onMore == null ? null : (c) => widget.onMore!(c.seat!),
                      onTask: widget.onTask,
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 4,
                right: 4,
                child: Semantics(
                  button: true,
                  label: 'Fit the graph to the screen',
                  excludeSemantics: true,
                  onTap: () => _view.value = _fit(routed.size, port, all: true),
                  child: SizedBox.square(
                    dimension: 44,
                    child: IconButton(
                      tooltip: 'Fit',
                      onPressed: () => _view.value = _fit(routed.size, port, all: true),
                      icon: Icon(Icons.fit_screen_outlined, size: 22, color: k.muted),
                    ),
                  ),
                ),
              ),
            ]),
          ),
        );
      }),
      const SizedBox(height: 12),
      GraphWireLegend({for (final w in model.wires) w.kind}),
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text('Pinch to zoom, drag to move. Tap a seat to open it.', style: TextStyle(fontSize: 12, color: k.muted)),
      ),
    ]);
  }
}


/// The rig's graph on a phone: the seats by pod as cards, each with its wires (the wide graph is for the Mac).
class RigGraphPhone extends StatelessWidget {
  const RigGraphPhone({super.key, required this.seats, required this.topology, required this.queue, required this.onOpen, this.onMore});
  final List<Seat> seats;
  final RigTopology? topology;
  final List<QueueItem> queue;
  final void Function(Seat) onOpen;
  final void Function(Seat)? onMore;

  @override
  Widget build(BuildContext context) => withFeed(activeFeedOf(context), (feed) => _build(context, feed));

  Widget _build(BuildContext context, HostFeed? feed) {
    final model = GraphModel.build(seats, topology, queue, waits: feed?.waits);
    final k = Tokens.of(context);
    final byId = model.byId;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = 0; i < model.pods.length; i++)
        if (model.pods[i] != youId) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 4, 0, 10),
            child: Row(children: [
              Expanded(child: Text(model.pods[i], style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: k.ink))),
              Text(_seats(model.cards.where((c) => c.pod == i).length), style: TextStyle(fontSize: 12, color: k.muted)),
            ]),
          ),
          for (final c in model.cards.where((c) => c.pod == i))
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: GraphSeatCard(
                c,
                selected: false,
                onTap: () => c.seat == null ? null : onOpen(c.seat!),
                onLongPress: c.seat == null || onMore == null ? null : () => onMore!(c.seat!),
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
}

String _seats(int n) => n == 1 ? '1 seat' : '$n seats';

/// A wire of a card in the phone's list: its line, the seat it goes to, its task and what it is.
class GraphWireRow extends StatelessWidget {
  const GraphWireRow(this.wire, this.to, {super.key});
  final GraphWire wire;
  final GraphCardData to;

  static String kindWord(WireKind k) => switch (k) {
        WireKind.flight => 'Handed over now',
        WireKind.blocked => 'Waits for another agent',
        WireKind.blockedYou => 'Waiting for you',
        WireKind.needsYou => 'Waiting for you',
        WireKind.next => 'Next step',
        WireKind.spec => 'Gives work to',
        WireKind.observes => 'Watches',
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
                child: Text(to.logicalId, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: fontText, fontSize: 12, fontWeight: FontWeight.w600, color: k.ink)),
              ),
              Text([if (wire.item != null) taskTitle(wire.item!), kindWord(wire.kind)].join(' · '), style: metaText(context, size: 12)),
            ]),
          ),
        ),
      ]),
    );
  }
}
