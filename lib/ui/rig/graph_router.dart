import 'dart:math';
import 'dart:ui';

import 'graph_grid.dart';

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
  RoutedWire(this.id, this.points, this.chipAt, this.dots, {this.tall = true});

  /// Whether the router found room for a two-line label at [chipAt]; else the chip draws one line.
  final bool tall;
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
  RoutedGraph(this.size, this.pods, this.cards, this.wires, {this.squeezed = false});
  final Size size;

  /// Some wire had to be put closer to another than it should be (the gutters were too narrow).
  final bool squeezed;

  /// The frame of each pod, by index.
  final List<Rect> pods;
  final Map<String, Rect> cards;
  final Map<String, RoutedWire> wires;
}

/// Lays pods out as columns with a gutter between them, gives every wire its own place on the two cards it joins (a port on a card's right
/// edge, one on the other's left, 24 px apart), and routes it at right angles on a grid ([GridRouter]): around every card and pod title,
/// never along a track another wire uses, crossing one only at right angles, keeping to the gutters and the margins above and under the pods
/// (the same on both sides, so the drawing is centred) rather than through a pod. A wire arrives going right, so its arrowhead lands on
/// its own port. If the grid has no way for one (a crowded gap) it is a plain elbow, which may lie over another wire.
///
/// Not handled: a pod's cards in one column only (a very tall pod is tall; a very wide rig is wide, for the page to pan).
class RigGraphRouter {
  static const cardW = 172.0;
  static const cardH = 76.0;
  static const podPad = 12.0;
  static const podHeader = 30.0;
  static const cardGap = 34.0; // room for a wire or two to cross between cards
  static const gridPitch = 6.0;
  /// Between the ports on a card's edge: room for a chip on each of two wires side by side.
  static const portPitch = 36.0; // a multiple of the grid; a two-line chip (32) on each of two wires has 4 between
  /// What a gutter or margin holds per wire.
  static const track = 12.0;

  static const chipW = 100.0;
  static const chipH = 20.0;

  /// The box a chip is drawn in (a label of two lines, a little wider than one): the router places and spaces chips by it.
  static const chipBoxW = chipW + 16, chipBoxH = 32.0;
  static const gutterBase = chipW + 24; // a chip fits between two pods
  static const margin = 16.0; // above and under
  static const trim = 8.0; // what is left round the drawing's extent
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
  static const stubOut = 12.0; // a wire's grid route starts and ends this far outside its pods' borders, so no lane runs beside a border
  static const maxCardExtra = 108.0; // a card at most 280 wide

  static final _cache = <String, RoutedGraph>{};

  static RoutedGraph _route(int podCount, List<RouterCard> cards, List<RouterWire> wires, double gutterExtra, double gapExtra, double cardExtra) {
    // The same layout is asked for on every hover and frame: keep the last few.
    final key = '$podCount|$gutterExtra|$gapExtra|$cardExtra|${[for (final c in cards) '${c.id},${c.pod},${c.height},${c.width}']}|${[for (final w in wires) '${w.id},${w.from},${w.to}']}';
    final hit = _cache[key];
    if (hit != null) return hit;
    // A gap too narrow for its wires to keep apart is widened (all the inner gutters, 24 px at a time) rather than squeezed.
    var routed = _layout(podCount, cards, wires, gutterExtra, gapExtra, cardExtra, 0);
    for (var widen = 24.0; widen <= 96 && routed.squeezed; widen += 24) {
      routed = _layout(podCount, cards, wires, gutterExtra, gapExtra, cardExtra, widen);
    }
    if (_cache.length > 12) _cache.remove(_cache.keys.first);
    return _cache[key] = routed;
  }

  static RoutedGraph _layout(int podCount, List<RouterCard> cards, List<RouterWire> wires, double gutterExtra, double gapExtra, double cardExtra, double widen) {
    final cw = cardW + cardExtra;
    final byId = {for (final c in cards) c.id: c};
    final ok = [
      for (final w in wires)
        if (byId.containsKey(w.from) && byId.containsKey(w.to) && w.from != w.to) w
    ];
    // Room for the wires: a gutter holds a track for each wire that has to pass or end in it, the margins above and under the pods one for
    // each wire that must go round (to a pod further away, or back).
    final use = List.filled(podCount + 1, 0);
    var round = 0;
    for (final w in ok) {
      final a = byId[w.from]!.pod, b = byId[w.to]!.pod;
      for (var g = min(a + 1, b); g <= max(a + 1, b); g++) {
        use[g]++;
      }
      if (b <= a || b - a > 1) round++;
    }
    final gutterW = [
      for (final (i, u) in use.indexed)
        i == 0 || i == podCount ? (u == 0 ? 0.0 : 24.0 + min(u, 6) * track) : max(gutterBase, 24.0 + min(u, 8) * track) + gutterExtra + widen
    ];
    final edge = round == 0 ? margin : 24.0 + min(10, (round + 1) ~/ 2) * track; // the same above and under: the drawing is centred
    final colX = <double>[];
    var x = marginX + gutterW[0];
    // A pod is as wide as its widest card.
    final podWs = [for (var i = 0; i < podCount; i++) cards.where((c) => c.pod == i).map((c) => c.width ?? cw).fold(0.0, max) + 2 * podPad];
    for (var i = 0; i < podCount; i++) {
      colX.add(x);
      x += podWs[i] + gutterW[i + 1];
    }
    final top = edge;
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
    final width = (colX.isEmpty ? marginX : colX.last + podWs.last) + gutterW.last + marginX;
    final height = bottom + edge;

    // Ports: each wire has its own place on the two cards it joins, in the order of the cards it goes to or comes from (fewest crossings).
    double cy(String id) => cardRects[id]!.center.dy;
    // Two seats stacked in one pod: a short straight vertical wire from the upper card's bottom to the lower card's top (no port, no loop).
    final order0 = [for (var i = 0; i < podCount; i++) [for (final c in cards) if (c.pod == i) c.id]];
    final stacked = <String, List<RouterWire>>{}; // by the pair, upper card first
    for (final w in ok) {
      final a = byId[w.from]!, b = byId[w.to]!;
      if (a.pod != b.pod) continue;
      final seats = order0[a.pod], i = seats.indexOf(a.id), j = seats.indexOf(b.id);
      if ((i - j).abs() == 1) (stacked['${seats[min(i, j)]}|${seats[max(i, j)]}'] ??= []).add(w);
    }
    final stackedIds = {for (final l in stacked.values) for (final w in l) w.id};
    final leaving = <String, List<RouterWire>>{}, entering = <String, List<RouterWire>>{};
    for (final w in ok) {
      if (stackedIds.contains(w.id)) continue;
      (leaving[w.from] ??= []).add(w);
      (entering[w.to] ??= []).add(w);
    }
    final portFrom = <String, double>{}, portTo = <String, double>{};
    void ports(Map<String, List<RouterWire>> of, Map<String, double> out, String Function(RouterWire) other) {
      of.forEach((id, list) {
        final r = cardRects[id]!;
        list.sort((a, b) {
          final c = cy(other(a)).compareTo(cy(other(b)));
          return c != 0 ? c : a.id.compareTo(b.id);
        });
        final pitch = list.length <= 1 ? 0.0 : min(portPitch, (r.height - 24) / (list.length - 1));
        for (final (i, w) in list.indexed) {
          out[w.id] = ((r.center.dy + (i - (list.length - 1) / 2) * pitch) / gridPitch).round() * gridPitch;
        }
      });
    }

    ports(leaving, portFrom, (w) => w.to);
    ports(entering, portTo, (w) => w.from);

    final grid = GridRouter(Size(width, height), pitch: gridPitch);
    for (final c in cardRects.values) {
      grid.block(c);
    }
    // A pod is an obstacle (its padding and border too): the only thing that enters one is the stub into a card's port.
    for (final p in podRects) {
      grid.block(p);
      grid.frame(p);
    }
    grid.sharedMinY = podRects.isEmpty ? 0 : podRects.map((p) => p.bottom).reduce(max);
    var squeezed = false;
    final routed = <String, RoutedWire>{};
    stacked.forEach((pair, list) {
      final up = cardRects[pair.split('|').first]!, down = cardRects[pair.split('|').last]!;
      for (final (i, w) in list.indexed) {
        final x = up.center.dx + (i - (list.length - 1) / 2) * (chipW + 4);
        final pts = w.from == pair.split('|').first ? [Offset(x, up.bottom), Offset(x, down.top)] : [Offset(x, down.top), Offset(x, up.bottom)];
        routed[w.id] = RoutedWire(w.id, pts, _chip(pts), const []);
      }
    });
    // The short ones first: they stay straight, the long ones go round them. Observes share one lane under the pods.
    // Each pod's wires start (or end) at their own distance out from its border, by port, so no two share the column the others reach it by.
    final outAt = <String, double>{}, inAt = <String, double>{};
    for (var pod = 0; pod < podCount; pod++) {
      final leave = [for (final w in ok) if (!stackedIds.contains(w.id) && byId[w.from]!.pod == pod) w]..sort((a, b) => portFrom[a.id]!.compareTo(portFrom[b.id]!));
      final enter = [for (final w in ok) if (!stackedIds.contains(w.id) && byId[w.to]!.pod == pod) w]..sort((a, b) => portTo[a.id]!.compareTo(portTo[b.id]!));
      for (final (i, w) in leave.indexed) {
        outAt[w.id] = stubOut + i * track;
      }
      for (final (i, w) in enter.indexed) {
        inAt[w.id] = stubOut + i * track;
      }
    }
    final order = [...ok.where((w) => !stackedIds.contains(w.id))]..sort((a, b) {
        if (a.below != b.below) return a.below ? 1 : -1;
        return ((cardRects[a.from]!.center - cardRects[a.to]!.center).distance).compareTo((cardRects[b.from]!.center - cardRects[b.to]!.center).distance);
      });
    for (final w in order) {
      final a = cardRects[w.from]!, b = cardRects[w.to]!;
      final pa = podRects[byId[w.from]!.pod], pb = podRects[byId[w.to]!.pod];
      final tipA = Offset(a.right, portFrom[w.id]!), tipB = Offset(b.left, portTo[w.id]!);
      // From the border of the card's pod to the border of the other's: the stubs inside the pods are straight.
      final from = Offset(pa.right + outAt[w.id]!, tipA.dy), to = Offset(pb.left - inAt[w.id]!, tipB.dy);
      var pts = grid.route(from, to, shared: w.below, apart: true);
      if (pts == null) {
        squeezed = true;
        pts = grid.route(from, to, shared: w.below);
      }
      if (pts == null) {
        // The staggered ends were taken: the plain ones, a stub's length out.
        final f2 = Offset(pa.right + stubOut, tipA.dy), t2 = Offset(pb.left - stubOut, tipB.dy);
        pts = grid.route(f2, t2, shared: w.below) ?? grid.route(Offset(pa.right, tipA.dy), Offset(pb.left, tipB.dy), shared: w.below);
      }
      // No way through (a crowded gap): a plain elbow, which may lie over another wire.
      pts ??= [from, Offset((from.dx + to.dx) / 2, from.dy), Offset((from.dx + to.dx) / 2, to.dy), to];
      pts = _dedupe([tipA, ...pts, tipB]);
      routed[w.id] = RoutedWire(w.id, pts, _chip(pts), const []);
    }
    _placeChips(routed, cardRects.values.toList(), {for (final w in ok) if (w.live) w.id}, podRects);
    // Trim the empty margins to what is drawn (pods, wires, chips), so the space above and under the drawing is the page's to centre.
    var minY = double.infinity, maxY = -double.infinity;
    void see(double y) {
      minY = min(minY, y);
      maxY = max(maxY, y);
    }

    for (final r in podRects) {
      see(r.top);
      see(r.bottom);
    }
    for (final w in routed.values) {
      for (final p in w.points) {
        see(p.dy);
      }
      final half = (w.tall ? chipBoxH : chipH) / 2;
      see(w.chipAt.dy - half);
      see(w.chipAt.dy + half);
    }
    final dy = minY.isFinite ? trim - minY : 0.0;
    Offset down(Offset o) => o.translate(0, dy);
    return RoutedGraph(
      Size(width, minY.isFinite ? maxY - minY + 2 * trim : height),
      [for (final r in podRects) r.shift(Offset(0, dy))],
      {for (final e in cardRects.entries) e.key: e.value.shift(Offset(0, dy))},
      {for (final w in routed.values) w.id: RoutedWire(w.id, [for (final p in w.points) down(p)], down(w.chipAt), [for (final d in w.dots) down(d)], tall: w.tall)},
      squeezed: squeezed,
    );
  }

  /// Moves each chip to a spot on its own wire where it covers no other wire, no card and no other chip: along each long horizontal
  /// run of the wire, the middle first, then either side of it. A wire with no such spot keeps its default place.
  static void _placeChips(Map<String, RoutedWire> routed, List<Rect> cards, Set<String> live, List<Rect> pods) {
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
        // A pod's border is a line too: a chip never sits on one.
        for (final p in pods) ...[(p.topLeft, p.topRight), (p.topRight, p.bottomRight), (p.bottomRight, p.bottomLeft), (p.bottomLeft, p.topLeft)],
      ];
      bool free(Offset c, bool apart, bool tall) {
        final box = tall ? Rect.fromCenter(center: c, width: chipBoxW, height: chipBoxH) : Rect.fromCenter(center: c, width: chipW, height: chipH);
        // Sharing a spot (wires into one card) means the very same spot, never a partly covered chip.
        if (solid.any(box.overlaps) || taken.any((t) => box.overlaps(t) && (apart || t.center != c))) return false;
        return !lines.any((l) => !(l.$1.dy == c.dy && l.$2.dy == c.dy) && Rect.fromPoints(l.$1, l.$2).inflate(1.5).overlaps(box));
      }

      Offset? pick;
      var pickTall = true;
      // First with room for a two-line label; failing that, for one line (the chip then draws one).
      for (final tall in const [true, false]) {
      if (pick != null) break;
      pickTall = tall;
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
            // just outside the sender's pod, in the gutter
            for (final p in pods)
              if (dir > 0 && p.right > a.dx && p.right < b.dx && a.dy > p.top && a.dy < p.bottom) Offset(p.right + chipW / 2 + 4, a.dy),
            for (final t in const [0.5, 0.3, 0.7, 0.15, 0.85]) Offset(a.dx + (b.dx - a.dx) * t, a.dy),
            Offset(b.dx - dir * (chipW / 2 + 4), a.dy),
            // Failing those, anywhere along the run.
            for (var d = chipW / 2 + 4; d < (b.dx - a.dx).abs() - chipW / 2 - 4; d += 8) Offset(a.dx + dir * d, a.dy),
          ]) {
            if (free(c, apart, tall)) {
              pick = c;
              break;
            }
          }
        }
        if (pick != null) break;
      }
      // No room on a horizontal run (a short bracket): on a vertical one.
      for (final apart in const [true, false]) {
        for (var i = own.length - 2; i >= 0 && pick == null; i--) {
          final a = own[i], b = own[i + 1];
          if (a.dx != b.dx || (b.dy - a.dy).abs() < (tall ? chipBoxH : chipH) + 8) continue;
          for (final t in const [0.5, 0.3, 0.7, 0.15, 0.85]) {
            final c = Offset(a.dx, a.dy + (b.dy - a.dy) * t);
            if (free(c, apart, tall)) {
              pick = c;
              break;
            }
          }
        }
        if (pick != null) break;
      }
      }
      final at = pick ?? r.chipAt;
      final tall = pick != null && pickTall;
      routed[r.id] = RoutedWire(r.id, r.points, at, r.dots, tall: tall);
      taken.add(tall ? Rect.fromCenter(center: at, width: chipBoxW + 4, height: chipBoxH + 4) : Rect.fromCenter(center: at, width: chipW + 4, height: chipH + 4));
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
