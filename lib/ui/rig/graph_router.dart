import 'dart:math';
import 'dart:ui';

/// A card to place: its id, the pod it is in (pods are columns, left to right in [podCount] order) and its height.
class RouterCard {
  const RouterCard(this.id, this.pod, {this.height = RigGraphRouter.cardH, this.width});
  final String id;
  final int pod;
  final double height;

  /// A fixed width (the you card is a small pill); null is the cards' width, which widens to fill the page.
  final double? width;
}

/// A wire from one card to another. [below]: it runs in the corridor under the pods, else the one above them.
class RouterWire {
  const RouterWire(this.id, this.from, this.to, {this.below = false, this.live = true});
  final String id;
  final String from;
  final String to;
  final bool below;

  /// Drawn without anyone pointing at a seat: a chip keeps off these only (the others show for one seat, under the chip).
  final bool live;
}

/// A routed wire: right-angle [points] (the path with its corners rounded is [path]), the spot for its chip, and the spots where
/// wires that share an end split off the shared trunk (a dot).
class RoutedWire {
  RoutedWire(this.id, this.points, this.chipAt, this.dots);
  final String id;
  final List<Offset> points;
  final Offset chipAt;
  final List<Offset> dots;

  /// [points] with every corner rounded by [radius].
  Path path([double radius = 8]) {
    final p = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length - 1; i++) {
      final a = points[i - 1], b = points[i], c = points[i + 1];
      final r = min(radius, min((b - a).distance, (c - b).distance) / 2);
      final from = b + (a - b) / (a - b).distance * r, to = b + (c - b) / (c - b).distance * r;
      p
        ..lineTo(from.dx, from.dy)
        ..quadraticBezierTo(b.dx, b.dy, to.dx, to.dy);
    }
    p.lineTo(points.last.dx, points.last.dy);
    return p;
  }
}

class RoutedGraph {
  RoutedGraph(this.size, this.pods, this.cards, this.wires);
  final Size size;

  /// The frame of each pod, by index.
  final List<Rect> pods;
  final Map<String, Rect> cards;
  final Map<String, RoutedWire> wires;
}

/// Lays pods out as columns with a gutter between them and routes every wire at right angles so that none crosses a card.
///
/// A wire leaves its card on the right and enters the next on the left. Between neighbouring columns it takes a lane in the gutter
/// between them. Any other pair (a pod further away, or an earlier one) goes out into the gutter beside its own column, along the
/// corridor above (or, for [RouterWire.below], under) all the pods, and down a lane in the gutter before the target's column: a card
/// is never on that way. Two cards of one pod are joined by a bracket in the gutter on the left of their column. Wires from one card
/// share their first lane (a trunk), as do wires into one card their last.
///
/// Not handled: a pod's cards in one column only (a very tall pod is tall; a very wide rig is wide, for the page to pan); a lane
/// is 14 px, so a gutter with many wires widens (no limit, no avoiding of wires over each other); wires between the same two cards
/// in both directions run on top of each other.
class RigGraphRouter {
  static const cardW = 172.0;
  static const cardH = 92.0;
  static const podPad = 12.0;
  static const podHeader = 30.0;
  static const cardGap = 10.0;
  /// Between the rows of two wires of one pair on a card: room for a chip on each.
  static const dupGap = chipH + 2;
  static const lane = 14.0; // 10 px or more on a page where the Mac fits the graph down to 0.75

  /// Between the parallel runs of the corridors above and under the pods (the gutters' lanes are [lane]).
  static const corridorStep = 12.0;
  static const chipW = 56.0;
  static const chipH = 20.0;
  static const gutterBase = 76.0;
  static const margin = 16.0; // above and under
  static const marginX = 1.0; // at the sides: the page's own padding is the edge

  /// The layout at its own size; with [fillWidth] and [fillHeight] (a page's room) larger than that, the cards widen (to [cardW] +
  /// [maxCardExtra] at most), the gutters between the pods grow until the last pod ends at [fillWidth], and the cards of a pod spread
  /// by at most [maxSpread] more between two (only where the pods are shorter than [fillHeight]). Text keeps its size; a page
  /// smaller than the layout changes nothing.
  static RoutedGraph route(int podCount, List<RouterCard> cards, List<RouterWire> wires, {double fillWidth = 0, double fillHeight = 0}) {
    final base = _route(podCount, cards, wires, 0, 0, 0);
    final extra = fillWidth - base.size.width;
    var cardExtra = 0.0, gutterExtra = 0.0;
    if (extra > 0 && podCount > 0) {
      // Only pods with a card that widens take part (a fixed-width pod stays as it is).
      final widening = max(1, {for (final c in cards) if (c.width == null) c.pod}.length);
      cardExtra = podCount == 1 ? min(maxCardExtra, extra) : min(maxCardExtra, extra * 0.4 / widening);
      gutterExtra = podCount > 1 ? (extra - widening * cardExtra) / (podCount - 1) : 0;
    }
    var rows = 1;
    for (var i = 0; i < podCount; i++) {
      rows = max(rows, cards.where((c) => c.pod == i).length);
    }
    final gapExtra = fillHeight > base.size.height && rows > 1 ? min(maxSpread, (fillHeight - base.size.height) / (rows - 1)) : 0.0;
    return cardExtra == 0 && gutterExtra == 0 && gapExtra == 0 ? base : _route(podCount, cards, wires, gutterExtra, gapExtra, cardExtra);
  }

  static const maxSpread = 24.0;
  static const maxCardExtra = 108.0; // a card at most 280 wide

  static RoutedGraph _route(int podCount, List<RouterCard> cards, List<RouterWire> wires, double gutterExtra, double gapExtra, double cardExtra) {
    final cw = cardW + cardExtra;
    final byId = {for (final c in cards) c.id: c};
    final ok = [
      for (final w in wires)
        if (byId.containsKey(w.from) && byId.containsKey(w.to) && w.from != w.to) w
    ];
    // Lanes. A gutter g is left of column g (g = podCount is the one after the last). Key: the card whose trunk it is.
    final lanes = List.generate(podCount + 1, (_) => <String, int>{});
    int laneIn(int g, String key) => lanes[g].putIfAbsent(key, () => lanes[g].length);
    final corridor = {false: <String, int>{}, true: <String, int>{}};
    int corridorLane(bool below, String key) => corridor[below]!.putIfAbsent(key, () => corridor[below]!.length);
    final plans = <String, _Plan>{};
    // The n-th wire between one pair of cards (a blocked task and the next hop, say) gets lanes of its own and its own rows on the
    // two cards, 10 px under the one before, so none lies on another.
    final nth = <String, int>{};
    final dup = <String, int>{};
    // The wires into one card come in on rows of their own, [dupGap] apart: [rank] is a wire's place among them, [into] how many.
    // A bracket (two cards of one pod) leaves a card's left edge too, so it takes one of those rows ([startRank]).
    final rank = <String, int>{}, startRank = <String, int>{}, into = <String, int>{};
    for (final w in ok) {
      dup[w.id] = nth.update('${w.from}>${w.to}', (n) => n + 1, ifAbsent: () => 0);
      rank[w.id] = into.update(w.to, (n) => n + 1, ifAbsent: () => 1) - 1;
      if (byId[w.from]!.pod == byId[w.to]!.pod) startRank[w.id] = into.update(w.from, (n) => n + 1, ifAbsent: () => 1) - 1;
    }
    double row(String card, int r) => (r - (into[card]! - 1) / 2) * dupGap;
    for (final w in ok) {
      final a = byId[w.from]!.pod, b = byId[w.to]!.pod;
      final n = dup[w.id]!, tag = n == 0 ? '' : '#$n';
      if (a == b) {
        plans[w.id] = _Plan.bracket(laneIn(a, '${w.from}|${w.to}$tag'));
      } else if (b == a + 1) {
        plans[w.id] = _Plan.adjacent(laneIn(b, '${w.from}$tag'));
      } else {
        plans[w.id] = _Plan.corridor(laneIn(a + 1, '${w.from}$tag'), corridorLane(w.below, '${w.from}$tag'), laneIn(b, 'to|${w.to}$tag'));
      }
    }

    // Geometry: column x from the gutters' widths, card y from each pod's stack.
    // The outer gutters (before the first pod, after the last) hold only the lanes that reach them: the graph starts at the page's left
    // edge and ends at its right one. The inner ones are where the extra width goes.
    final gutterW = [
      for (final (i, g) in lanes.indexed)
        i == 0 || i == podCount ? (g.isEmpty ? 0.0 : 24.0 + (g.length - 1) * lane) : gutterBase + gutterExtra + max(0, g.length - 1) * lane + (g.isEmpty ? 0 : 6)
    ];
    final colX = <double>[];
    var x = marginX + gutterW[0];
    // A pod is as wide as its widest card.
    final podWs = [for (var i = 0; i < podCount; i++) cards.where((c) => c.pod == i).map((c) => c.width ?? cw).fold(0.0, max) + 2 * podPad];
    for (var i = 0; i < podCount; i++) {
      colX.add(x);
      x += podWs[i] + gutterW[i + 1];
    }
    final topLanes = corridor[false]!.length, bottomLanes = corridor[true]!.length;
    final top = margin + (topLanes == 0 ? 0 : 10 + topLanes * corridorStep);
    final cardRects = <String, Rect>{};
    final podRects = <Rect>[];
    var bottom = top;
    for (var i = 0; i < podCount; i++) {
      var y = top + podHeader;
      for (final c in cards.where((c) => c.pod == i)) {
        cardRects[c.id] = Rect.fromLTWH(colX[i] + podPad, y, c.width ?? cw, c.height);
        y += c.height + cardGap + gapExtra;
      }
      final h = (y - cardGap - gapExtra < top + podHeader ? top + podHeader : y - cardGap - gapExtra) + podPad - top;
      podRects.add(Rect.fromLTWH(colX[i], top, podWs[i], h));
      bottom = max(bottom, top + h);
    }
    double laneX(int g, int k) => (g == 0 ? marginX : colX[g - 1] + podWs[g - 1]) + 14 + k * lane;
    final routed = <String, RoutedWire>{};
    for (final w in ok) {
      final p = plans[w.id]!;
      final a = cardRects[w.from]!, b = cardRects[w.to]!;
      final ca = byId[w.from]!.pod, cb = byId[w.to]!.pod;
      final ya = a.center.dy + (startRank.containsKey(w.id) ? row(w.from, startRank[w.id]!) : dup[w.id]! * dupGap), yb = b.center.dy + row(w.to, rank[w.id]!);
      final List<Offset> pts;
      switch (p.kind) {
        case _Kind.bracket:
          final lx = laneX(ca, p.out);
          pts = [Offset(a.left, ya), Offset(lx, ya), Offset(lx, yb), Offset(b.left, yb)];
        case _Kind.adjacent:
          final lx = laneX(cb, p.out);
          pts = [Offset(a.right, ya), Offset(lx, ya), Offset(lx, yb), Offset(b.left, yb)];
        case _Kind.corridor:
          final out = laneX(ca + 1, p.out), into = laneX(cb, p.into);
          final cy = w.below ? bottom + 14 + p.corridor * corridorStep : top - 14 - p.corridor * corridorStep;
          pts = [Offset(a.right, ya), Offset(out, ya), Offset(out, cy), Offset(into, cy), Offset(into, yb), Offset(b.left, yb)];
      }
      routed[w.id] = RoutedWire(w.id, _dedupe(pts), _chip(pts), const []);
    }
    // Where wires of one card split off its trunk: a dot at the corner they share.
    for (final key in {for (final w in ok) w.from}) {
      final mine = [for (final w in ok) if (w.from == key) routed[w.id]!];
      for (final r in mine) {
        if (r.points.length > 1 && mine.where((o) => o.points.length > 1 && o.points[1] == r.points[1]).length > 1) {
          routed[r.id] = RoutedWire(r.id, r.points, r.chipAt, [r.points[1]]);
        }
      }
    }
    _placeChips(routed, cardRects.values.toList(), {for (final w in ok) if (w.live) w.id});
    final width = (colX.isEmpty ? marginX : colX.last + podWs.last) + gutterW.last + marginX;
    final height = bottom + (bottomLanes == 0 ? 0 : 14 + bottomLanes * corridorStep) + margin;
    return RoutedGraph(Size(width, height), podRects, cardRects, routed);
  }

  /// Moves each chip to a spot on its own wire where it covers no other wire, no card and no other chip: along each long horizontal
  /// run of the wire, the middle first, then either side of it. A wire with no such spot keeps its default place.
  static void _placeChips(Map<String, RoutedWire> routed, List<Rect> cards, Set<String> live) {
    final taken = <Rect>[];
    for (final r in routed.values) {
      final own = r.points;
      // What a chip must stay off. A segment on the very line of the candidate is the same line (wires into one card share their
      // last run), not another wire, so it does not count.
      final solid = <Rect>[...cards];
      final lines = <(Offset, Offset)>[
        for (final o in routed.values)
          if (o.id != r.id && live.contains(o.id))
            for (var i = 0; i < o.points.length - 1; i++) (o.points[i], o.points[i + 1]),
      ];
      bool free(Offset c, bool apart) {
        final box = Rect.fromCenter(center: c, width: chipW, height: chipH);
        if (solid.any(box.overlaps) || (apart && taken.any(box.overlaps))) return false;
        return !lines.any((l) => !(l.$1.dy == c.dy && l.$2.dy == c.dy) && Rect.fromPoints(l.$1, l.$2).inflate(1.5).overlaps(box));
      }

      Offset? pick;
      // Along each long horizontal run (the last first): its start (the sender's side), the middle, either side of it, then against its end, where the wire meets
      // the card (a gutter's lanes cross its start, so the end is often the one free place). Clear of other chips if it can be,
      // else on another chip's spot (wires into one card share their last run), but never on another wire.
      for (final apart in const [true, false]) {
        for (var i = own.length - 2; i >= 0 && pick == null; i--) {
          final a = own[i], b = own[i + 1];
          if (a.dy != b.dy || (b.dx - a.dx).abs() < chipW + 8) continue;
          final dir = b.dx > a.dx ? 1.0 : -1.0;
          for (final c in [
            Offset(a.dx + dir * (chipW / 2 + 4), a.dy), // nearest the sender: on a phone's first view it is the one that is not cut
            for (final t in const [0.5, 0.3, 0.7, 0.15, 0.85]) Offset(a.dx + (b.dx - a.dx) * t, a.dy),
            Offset(b.dx - dir * (chipW / 2 + 4), a.dy),
          ]) {
            if (free(c, apart)) {
              pick = c;
              break;
            }
          }
        }
        if (pick != null) break;
      }
      final at = pick ?? r.chipAt;
      routed[r.id] = RoutedWire(r.id, r.points, at, r.dots);
      taken.add(Rect.fromCenter(center: at, width: chipW + 4, height: chipH + 4));
    }
  }

  /// The points with repeated ones and mid-line ones taken out.
  static List<Offset> _dedupe(List<Offset> pts) {
    final out = <Offset>[];
    for (final p in pts) {
      if (out.isNotEmpty && out.last == p) continue;
      if (out.length >= 2) {
        final a = out[out.length - 2], b = out.last;
        if ((a.dx == b.dx && b.dx == p.dx) || (a.dy == b.dy && b.dy == p.dy)) out.removeLast();
      }
      out.add(p);
    }
    return out;
  }

  /// The middle of the last horizontal run that is long enough for a chip, else of the longest horizontal run: a chip is never on
  /// a vertical run. (Every wire ends in a horizontal run, into its card.)
  static Offset _chip(List<Offset> pts) {
    Offset? best;
    var bestLen = -1.0;
    for (var i = 0; i < pts.length - 1; i++) {
      final a = pts[i], b = pts[i + 1];
      if (a.dy != b.dy) continue;
      final len = (b.dx - a.dx).abs();
      if (len >= chipW + 8) {
        best = (a + b) / 2;
        bestLen = double.infinity;
      } else if (bestLen != double.infinity && len > bestLen) {
        best = (a + b) / 2;
        bestLen = len;
      }
    }
    return best ?? pts.first;
  }
}

enum _Kind { bracket, adjacent, corridor }

class _Plan {
  _Plan.bracket(this.out)
      : kind = _Kind.bracket,
        corridor = 0,
        into = 0;
  _Plan.adjacent(this.out)
      : kind = _Kind.adjacent,
        corridor = 0,
        into = 0;
  _Plan.corridor(this.out, this.corridor, this.into) : kind = _Kind.corridor;
  final _Kind kind;
  final int out;
  final int corridor;
  final int into;
}
