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
      for (final w in wires) {
        final r = out.wires[w.id];
        if (w.from == w.to) {
          expect(r, isNull);
          continue;
        }
        expect(r, isNotNull);
        final pts = r!.points;
        expect(pts.first.dx, anyOf(out.cards[w.from]!.right, out.cards[w.from]!.left), reason: 'leaves a card at its edge');
        expect(pts.last.dx, out.cards[w.to]!.left, reason: 'enters a card at its left edge');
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

  test('wires from one card share the first lane, and the split is a dot', () {
    final out = RigGraphRouter.route(3, [
      const RouterCard('x1', 0),
      const RouterCard('x2', 0),
      const RouterCard('a', 0),
      const RouterCard('b', 1),
      const RouterCard('c', 1),
    ], [
      const RouterWire('ab', 'a', 'b'),
      const RouterWire('ac', 'a', 'c'),
    ]);
    expect(out.wires['ab']!.points[1], out.wires['ac']!.points[1]);
    expect(out.wires['ab']!.dots, isNotEmpty);
  });

  test('a pod two columns on goes along the corridor above, one under it along the bottom', () {
    final cards = [const RouterCard('a', 0), const RouterCard('b', 2)];
    final up = RigGraphRouter.route(3, cards, [const RouterWire('w', 'a', 'b')]);
    final down = RigGraphRouter.route(3, cards, [const RouterWire('w', 'a', 'b', below: true)]);
    expect(up.wires['w']!.points.map((p) => p.dy).reduce(min), lessThan(up.pods.first.top));
    expect(down.wires['w']!.points.map((p) => p.dy).reduce(max), greaterThan(down.pods.first.bottom));
  });
}
