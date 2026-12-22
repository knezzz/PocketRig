import 'dart:math';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/rig/graph_model.dart';
import 'package:pocket_rig/ui/rig/graph_router.dart';

import 'golden/fixtures.dart';

QueueItem task(String id, String state, Seat from, Seat to) => QueueItem(
    id: id, summary: 'Do $id', state: state, sourceSession: from.sessionName, destinationSession: to.sessionName, updated: DateTime.utc(2026, 12, 15, 9));

/// What a routed graph must satisfy: wires share no run longer than a bend, none passes through a card, and the arrowheads into one card
/// land apart.
void expectClean(RoutedGraph g, {String? where, Set<String> shared = const {}}) {
  final segs = <(String, Offset, Offset)>[
    for (final w in g.wires.values)
      for (var i = 0; i < w.points.length - 1; i++) (w.id, w.points[i], w.points[i + 1]),
  ];
  for (var i = 0; i < segs.length; i++) {
    for (var j = i + 1; j < segs.length; j++) {
      final a = segs[i], b = segs[j];
      if (a.$1 == b.$1) continue;
      if ((a.$1.endsWith(':observes') && b.$1.endsWith(':observes')) || (shared.contains(a.$1) && shared.contains(b.$1))) continue; // observes share one lane under the pods, on purpose
      final ah = a.$2.dy == a.$3.dy, bh = b.$2.dy == b.$3.dy;
      if (ah != bh) continue;
      if (ah && (a.$2.dy - b.$2.dy).abs() < 4) {
        final lo = [a.$2.dx < a.$3.dx ? a.$2.dx : a.$3.dx, b.$2.dx < b.$3.dx ? b.$2.dx : b.$3.dx].reduce((x, y) => x > y ? x : y);
        final hi = [a.$2.dx > a.$3.dx ? a.$2.dx : a.$3.dx, b.$2.dx > b.$3.dx ? b.$2.dx : b.$3.dx].reduce((x, y) => x < y ? x : y);
        expect(hi - lo, lessThan(12), reason: '${a.$1} and ${b.$1} share a horizontal run ${where ?? ''}');
      }
      if (!ah && (a.$2.dx - b.$2.dx).abs() < 4) {
        final lo = [a.$2.dy < a.$3.dy ? a.$2.dy : a.$3.dy, b.$2.dy < b.$3.dy ? b.$2.dy : b.$3.dy].reduce((x, y) => x > y ? x : y);
        final hi = [a.$2.dy > a.$3.dy ? a.$2.dy : a.$3.dy, b.$2.dy > b.$3.dy ? b.$2.dy : b.$3.dy].reduce((x, y) => x < y ? x : y);
        expect(hi - lo, lessThan(12), reason: '${a.$1} and ${b.$1} share a vertical run ${where ?? ''}');
      }
    }
  }
  for (final s in segs) {
    final box = Rect.fromPoints(s.$2, s.$3);
    for (final e in g.cards.entries) {
      // The wire's own end touches its card's edge; anything deeper is a crossing.
      expect(box.overlaps(e.value.deflate(1)), isFalse, reason: '${s.$1} crosses card ${e.key} ${where ?? ''}');
    }
  }
  final ends = <String, List<double>>{};
  for (final w in g.wires.values) {
    final tip = w.points.last;
    for (final e in g.cards.entries) {
      if ((tip.dx - e.value.left).abs() < 1 && tip.dy >= e.value.top && tip.dy <= e.value.bottom) (ends[e.key] ??= []).add(tip.dy);
    }
  }
  ends.forEach((card, ys) {
    ys.sort();
    for (var i = 1; i < ys.length; i++) {
      expect(ys[i] - ys[i - 1], greaterThanOrEqualTo(10), reason: 'arrowheads into $card land apart ${where ?? ''}');
    }
  });
}

/// Two shared (observes) runs side by side are on one line or 10 px apart, never in between.
void expectSharedLanesExact(RoutedGraph g, Set<String> below, String where) {
  final obs = [for (final x in g.wires.values) if (below.contains(x.id)) x];
  for (var i = 0; i < obs.length; i++) {
    for (var j = i + 1; j < obs.length; j++) {
      for (var a = 0; a < obs[i].points.length - 1; a++) {
        for (var b = 0; b < obs[j].points.length - 1; b++) {
          final p = obs[i].points[a], q = obs[i].points[a + 1], r = obs[j].points[b], t = obs[j].points[b + 1];
          final v = p.dx == q.dx && r.dx == t.dx, h = p.dy == q.dy && r.dy == t.dy;
          if (!v && !h) continue;
          final gap = v ? (p.dx - r.dx).abs() : (p.dy - r.dy).abs();
          final lap = v
              ? min(max(p.dy, q.dy), max(r.dy, t.dy)) - max(min(p.dy, q.dy), min(r.dy, t.dy))
              : min(max(p.dx, q.dx), max(r.dx, t.dx)) - max(min(p.dx, q.dx), min(r.dx, t.dx));
          if (lap > 12 && gap > 0.5) expect(gap, greaterThanOrEqualTo(10), reason: '${obs[i].id} and ${obs[j].id} run $gap px apart $where');
        }
      }
    }
  }
}

/// What the person's live rig asked for: parallel runs of different wires at least 8 px apart, no run within 8 px of a card (but the
/// stub into its own port), arrowheads at one card edge at least 12 px apart, everything inside the drawing, no run along a pod's side.
void expectLive(RoutedGraph g, Set<String> shared, String where) {
  final segs = <(String, Offset, Offset)>[
    for (final w in g.wires.values)
      for (var i = 0; i < w.points.length - 1; i++) (w.id, w.points[i], w.points[i + 1]),
  ];
  final all = Rect.fromLTWH(0, 0, g.size.width, g.size.height);
  for (final w in g.wires.values) {
    for (final p in w.points) {
      expect(all.inflate(0.5).contains(p), isTrue, reason: '${w.id} leaves the drawing at $p $where');
    }
  }
  for (var i = 0; i < segs.length; i++) {
    for (var j = i + 1; j < segs.length; j++) {
      final a = segs[i], b = segs[j];
      if (a.$1 == b.$1 || (shared.contains(a.$1) && shared.contains(b.$1))) continue;
      final v = a.$2.dx == a.$3.dx && b.$2.dx == b.$3.dx, h = a.$2.dy == a.$3.dy && b.$2.dy == b.$3.dy;
      if (!v && !h) continue;
      final gap = v ? (a.$2.dx - b.$2.dx).abs() : (a.$2.dy - b.$2.dy).abs();
      final lap = v
          ? min(max(a.$2.dy, a.$3.dy), max(b.$2.dy, b.$3.dy)) - max(min(a.$2.dy, a.$3.dy), min(b.$2.dy, b.$3.dy))
          : min(max(a.$2.dx, a.$3.dx), max(b.$2.dx, b.$3.dx)) - max(min(a.$2.dx, a.$3.dx), min(b.$2.dx, b.$3.dx));
      if (lap > 1) expect(gap, greaterThanOrEqualTo(8), reason: '${a.$1} and ${b.$1} run $gap px apart $where');
    }
  }
  for (final s in segs) {
    final box = Rect.fromPoints(s.$2, s.$3);
    for (final e in g.cards.entries) {
      final near = box.overlaps(e.value.inflate(8).deflate(0.5));
      if (!near) continue;
      // Only the wire's own end may be near a card: a stub that reaches the card's edge.
      final stub = s.$2.dy == s.$3.dy && ((s.$3.dx - e.value.left).abs() < 1 || (s.$2.dx - e.value.left).abs() < 1 || (s.$3.dx - e.value.right).abs() < 1 || (s.$2.dx - e.value.right).abs() < 1) &&
          s.$2.dy > e.value.top && s.$2.dy < e.value.bottom;
      final vertical = s.$2.dx == s.$3.dx && g.wires[s.$1]!.points.length == 2; // a stacked pair's wire
      expect(stub || vertical, isTrue, reason: '${s.$1} runs within 8 px of card ${e.key} $where');
    }
  }
  for (final e in g.cards.entries) {
    final ys = [
      for (final w in g.wires.values)
        if ((w.points.last.dx - e.value.left).abs() < 1 && w.points.last.dy > e.value.top && w.points.last.dy < e.value.bottom) w.points.last.dy
    ]..sort();
    for (var i = 1; i < ys.length; i++) {
      expect(ys[i] - ys[i - 1], greaterThanOrEqualTo(12), reason: 'arrowheads into ${e.key} $where');
    }
  }
  for (final s in segs) {
    if (s.$2.dx != s.$3.dx) continue;
    for (final pod in g.pods) {
      final along = Rect.fromPoints(s.$2, s.$3).intersect(Rect.fromLTRB(0, pod.top, 1e6, pod.bottom));
      if (along.height < 12) continue;
      for (final side in [pod.left, pod.right]) {
        expect((s.$2.dx - side).abs(), greaterThanOrEqualTo(8), reason: '${s.$1} runs along a pod side $where');
      }
    }
  }
}

void main() {
  final seats = [for (final n in nodes['r-team']!) Seat.fromJson(n)];
  final topo = RigTopology.fromJson(teamTopology);
  Seat s(String l) => seats.firstWhere((x) => x.logicalId == l);
  final tasks = [
    task('qitem-1-aaaa', 'in-progress', s('lead'), s('dev1')),
    task('qitem-2-bbbb', 'pending', s('lead'), s('designer')),
    task('qitem-3-cccc', 'blocked', s('qa'), s('dev1')),
    task('qitem-4-dddd', 'pending', s('dev2'), s('review')),
    task('qitem-6-ffff', 'pending', s('pm'), s('designer')), // no link: a line of its own
  ];
  for (final withTasks in [false, true]) {
    for (final w in [900.0, 1240.0, 1500.0]) {
      test('the real rig\'s shape, ${withTasks ? 'with tasks' : 'bare'}, in $w px: no shared runs, nothing through a card, arrowheads apart', () {
        final m = GraphModel.build(seats, topo, withTasks ? tasks : []);
        final g = RigGraphRouter.route(m.pods.length, m.routerCards, m.routerWires, fillWidth: w, fillHeight: 420);
        expectClean(g, where: 'at $w');
        expectSharedLanesExact(g, {for (final x in m.routerWires) if (x.below) x.id}, 'at $w');
        // No wire runs up or down along a pod's side nearer than 10 px.
        for (final x in g.wires.values) {
          for (var i = 0; i < x.points.length - 1; i++) {
            final p = x.points[i], q = x.points[i + 1];
            if (p.dx != q.dx) continue;
            for (final pod in g.pods) {
              final along = Rect.fromPoints(p, q).intersect(Rect.fromLTRB(0, pod.top, 1e6, pod.bottom));
              if (along.height < 12) continue;
              for (final side in [pod.left, pod.right]) {
                expect((p.dx - side).abs(), greaterThanOrEqualTo(10), reason: '${x.id} runs along a pod side at $w');
              }
            }
          }
        }
      });
    }
  }

  test('the real rig with four tasks from the lead to the pm: no chip on a pod border, and the drawing starts 8 px in', () {
    final more = [
      ...tasks,
      task('qitem-7-aaaa', 'pending', s('lead'), s('pm')),
      task('qitem-7-bbbb', 'pending', s('lead'), s('pm')),
      task('qitem-7-cccc', 'in-progress', s('lead'), s('pm')),
      task('qitem-7-dddd', 'blocked', s('lead'), s('pm')),
    ];
    final m = GraphModel.build(seats, topo, more);
    final g = RigGraphRouter.route(m.pods.length, m.routerCards, m.routerWires, fillWidth: 940, fillHeight: 300);
    expectClean(g);
    for (final w in g.wires.values) {
      final box = Rect.fromCenter(center: w.chipAt, width: RigGraphRouter.chipW, height: RigGraphRouter.chipH);
      for (final pod in g.pods) {
        expect(!box.overlaps(pod.inflate(2)) || (pod.deflate(2).contains(box.topLeft) && pod.deflate(2).contains(box.bottomRight)), isTrue, reason: '${w.id} chip on a pod border');
      }
    }
    var top = double.infinity, bottom = -double.infinity;
    for (final w in g.wires.values) {
      for (final p in w.points) {
        top = top < p.dy ? top : p.dy;
        bottom = bottom > p.dy ? bottom : p.dy;
      }
      final half = (w.tall ? RigGraphRouter.chipBoxH : RigGraphRouter.chipH) / 2;
      top = top < w.chipAt.dy - half ? top : w.chipAt.dy - half;
      bottom = bottom > w.chipAt.dy + half ? bottom : w.chipAt.dy + half;
    }
    for (final r in g.pods) {
      top = top < r.top ? top : r.top;
      bottom = bottom > r.bottom ? bottom : r.bottom;
    }
    expect(top, lessThanOrEqualTo(8.5));
    expect(g.size.height - bottom, lessThanOrEqualTo(8.5), reason: 'equal room above and under the extent');
  });

  test('the real rig: shared lanes are exact at every width', () {
    for (var w = 900.0; w <= 1700; w += 20) {
      for (final withTasks in [false, true]) {
        final m = GraphModel.build(seats, topo, withTasks ? tasks : []);
        final g = RigGraphRouter.route(m.pods.length, m.routerCards, m.routerWires, fillWidth: w, fillHeight: 420);
        expectSharedLanesExact(g, {for (final x in m.routerWires) if (x.below) x.id}, 'at $w');
      }
    }
  });

  test('the live rig (its real spec: pm delegates to lead, lead to the other five, quality observes dev, the devs collaborate): the live acceptance at widths 760-1500', () {
    for (var w = 760.0; w <= 1500; w += 20) {
      for (final withTasks in [false, true]) {
        final m = GraphModel.build(seats, topo, withTasks ? tasks : []);
        final g = RigGraphRouter.route(m.pods.length, m.routerCards, m.routerWires, fillWidth: w, fillHeight: 420);
        expectLive(g, {for (final x in m.routerWires) if (x.below) x.id}, 'at $w${withTasks ? ' with tasks' : ''}');
      }
    }
  });

  test('random rigs of up to six pods and fourteen wires route clean', () {
    final rnd = Random(7);
    for (var n = 0; n < 40; n++) {
      final pods = 2 + rnd.nextInt(5);
      final cards = <RouterCard>[];
      for (var p = 0; p < pods; p++) {
        for (var k = 0; k < 1 + rnd.nextInt(3); k++) {
          cards.add(RouterCard('c$p.$k', p, height: 92));
        }
      }
      final wires = <RouterWire>[];
      for (var w = 0; w < 4 + rnd.nextInt(11); w++) {
        final a = cards[rnd.nextInt(cards.length)], b = cards[rnd.nextInt(cards.length)];
        if (a.id != b.id && !wires.any((x) => x.from == a.id && x.to == b.id)) wires.add(RouterWire('w$w', a.id, b.id, below: rnd.nextInt(3) == 0));
      }
      final g = RigGraphRouter.route(pods, cards, wires, fillWidth: 1240, fillHeight: 420);
      expectSharedLanesExact(g, {for (final w in wires) if (w.below) w.id}, 'random rig $n');
      expectClean(g, shared: {for (final w in wires) if (w.below) w.id}, where: 'random rig $n: ${wires.map((w) => '${w.from}>${w.to}').join(' ')}');
    }
  });
}
