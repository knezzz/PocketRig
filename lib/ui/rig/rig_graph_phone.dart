import 'package:flutter/material.dart';

import '../../models.dart';
import '../theme.dart';
import 'graph_model.dart';
import 'rig_graph.dart';

/// The rig's graph on a phone: the seats by pod as cards, each with its wires (the wide graph is for the Mac).
class RigGraphPhone extends StatelessWidget {
  const RigGraphPhone({super.key, required this.seats, required this.topology, required this.queue, required this.onOpen, this.onMore});
  final List<Seat> seats;
  final RigTopology? topology;
  final List<QueueItem> queue;
  final void Function(Seat) onOpen;
  final void Function(Seat)? onMore;

  @override
  Widget build(BuildContext context) {
    final model = GraphModel.build(seats, topology, queue);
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
                child: Text(to.logicalId, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: fontText, fontSize: 12, fontWeight: FontWeight.w600, color: k.ink)),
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
