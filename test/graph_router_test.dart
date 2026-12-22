import 'dart:math';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/rig/graph_router.dart';

/// Whether the right-angle run a to b goes through [r].
bool through(Offset a, Offset b, Rect r) {
  final box = Rect.fromPoints(a, b);
  return box.overlaps(r.deflate(1)) || (box.width == 0 && r.deflate(1).contains(a)) || (box.height == 0 && r.deflate(1).contains(a));
}

void main() {
  test('two parallel wires out of one card get chips whose drawn boxes (two lines high) do not overlap', () {
    final cards = [const RouterCard('a', 0), const RouterCard('b', 1), const RouterCard('c', 1)];
    final wires = [const RouterWire('w1', 'a', 'b'), const RouterWire('w2', 'a', 'c')];
    final out = RigGraphRouter.route(2, cards, wires);
    Rect box(String id) => out.wires[id]!.tall
        ? Rect.fromCenter(center: out.wires[id]!.chipAt, width: RigGraphRouter.chipBoxW, height: RigGraphRouter.chipBoxH)
        : Rect.fromCenter(center: out.wires[id]!.chipAt, width: RigGraphRouter.chipW, height: RigGraphRouter.chipH);
    expect(box('w1').overlaps(box('w2')), isFalse, reason: 'the chips are placed by the box they are drawn in (two lines where the router had room, else one)');
  });

  test('wires between pods in a row never go through a card, whichever way they run', () {
    final rnd = Random(7);
    for (var round = 0; round < 60; round++) {
      final pods = 1 + rnd.nextInt(6);
      final cards = <RouterCard>[
        for (var p = 0; p < pods; p++)
          for (var i = 0; i < 1 + rnd.nextInt(4); i++) RouterCard('c$p.$i', p)
      ];
      final wires = <RouterWire>[
        for (var i = 0; i < 2 + rnd.nextInt(12); i++)
          RouterWire('w$i', cards[rnd.nextInt(cards.length)].id, cards[rnd.nextInt(cards.length)].id, below: rnd.nextBool())
      ];
      final out = RigGraphRouter.route(pods, cards, wires);
      final boxes = [
        for (final w in out.wires.values)
          Rect.fromCenter(center: w.chipAt, width: w.tall ? RigGraphRouter.chipBoxW : RigGraphRouter.chipW, height: w.tall ? RigGraphRouter.chipBoxH : RigGraphRouter.chipH)
      ];
      var overlaps = 0;
      for (var i = 0; i < boxes.length; i++) {
        for (var j = i + 1; j < boxes.length; j++) {
          if (boxes[i].overlaps(boxes[j]) && boxes[i].center != boxes[j].center) overlaps++;
        }
      }
      // Chips are apart or on the very same spot (wires into one card share it); only a chip that found no room at all (one line, default place) may touch.
      expect(overlaps, lessThanOrEqualTo(out.wires.values.where((w) => !w.tall).length), reason: 'round $round');
      for (final w in wires) {
        final r = out.wires[w.id];
        if (w.from == w.to) {
          expect(r, isNull);
          continue;
        }
        expect(r, isNotNull);
        final pts = r!.points;
        // A wire between seats stacked in one pod runs from one card's bottom to the other's top; any other leaves at a side edge and enters at the left.
        final a = out.cards[w.from]!, b = out.cards[w.to]!, stacked = pts.length == 2 && pts.first.dx == pts.last.dx;
        if (stacked) {
          expect(pts.first.dy, anyOf(a.bottom, a.top), reason: 'leaves a card at its edge');
          expect(pts.last.dy, anyOf(b.top, b.bottom), reason: 'enters a card at its edge');
        } else {
          expect(pts.first.dx, anyOf(a.right, a.left), reason: 'leaves a card at its edge');
          expect(pts.last.dx, b.left, reason: 'enters a card at its left edge');
        }
        for (var i = 0; i < pts.length - 1; i++) {
          expect(pts[i].dx == pts[i + 1].dx || pts[i].dy == pts[i + 1].dy, isTrue, reason: 'right angles');
          for (final c in out.cards.entries) {
            expect(through(pts[i], pts[i + 1], c.value), isFalse, reason: '${w.id} (${w.from} to ${w.to}) crosses ${c.key}');
          }
        }
        expect(out.size.contains(pts.first), isTrue);
        expect(out.size.width, greaterThan(pts.map((p) => p.dx).reduce(max)));
        expect(r.path().computeMetrics().first.length, greaterThan(0));
      }
    }
  });
}
