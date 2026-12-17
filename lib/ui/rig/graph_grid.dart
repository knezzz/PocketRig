import 'dart:typed_data';
import 'dart:ui';

/// Routes right-angle wires on a grid of [pitch] px: around blocked rectangles (cards, pod titles), never along a cell another wire
/// already uses, crossing one only at right angles, with a price on bends, crossings, running right beside another wire and running
/// along a pod's border. Each wire leaves its start going right and arrives at its end going right (a card's right edge to another's left).
class GridRouter {
  GridRouter(Size size, {this.pitch = 6})
      : nx = (size.width / pitch).ceil() + 2,
        ny = (size.height / pitch).ceil() + 2 {
    _blocked = Uint8List(nx * ny);
    _occ = Uint8List(nx * ny);
    _frame = Uint8List(nx * ny);
  }

  final double pitch;
  final int nx, ny;
  late final Uint8List _blocked, _occ, _frame; // _occ: 1 = a wire runs across it horizontally, 2 = vertically; _frame: 1 = on a pod's left/right border, 2 = top/bottom

  static const _dx = [1, 0, -1, 0]; // right, down, left, up
  static const _dy = [0, 1, 0, -1];
  static const _step = 10, _bend = 30, _cross = 50, _beside = 24, _onFrame = 120, _inPod = 12, _merge = 2, _above = 6;

  /// Shared wires (observes) keep to the margin under the pods: a cell above this y costs them extra.
  double sharedMinY = 0;

  int _ix(double x) => (x / pitch).round();

  /// Snaps a coordinate to the grid.
  double snap(double v) => (v / pitch).round() * pitch;

  /// Blocks the cells whose centre is strictly inside [r] grown by [by].
  void block(Rect r, {double by = 3}) {
    final g = r.inflate(by);
    for (var iy = (g.top / pitch).floor(); iy <= (g.bottom / pitch).ceil(); iy++) {
      for (var ix = (g.left / pitch).floor(); ix <= (g.right / pitch).ceil(); ix++) {
        final x = ix * pitch, y = iy * pitch;
        if (x > g.left && x < g.right && y > g.top && y < g.bottom && _in(ix, iy)) _blocked[iy * nx + ix] = 1;
      }
    }
  }

  /// Marks a pod's border and the 12 px about it: running along it costs extra (a chip is 20 px tall, so a wire nearer than that to a border
  /// leaves it no place).
  void frame(Rect r) {
    const near = 12.0;
    for (var iy = ((r.top - near) / pitch).floor(); iy <= ((r.bottom + near) / pitch).ceil(); iy++) {
      for (var ix = ((r.left - near) / pitch).floor(); ix <= ((r.right + near) / pitch).ceil(); ix++) {
        final x = ix * pitch, y = iy * pitch;
        if (!_in(ix, iy)) continue;
        final withinX = x >= r.left - near && x <= r.right + near, withinY = y >= r.top - near && y <= r.bottom + near;
        if (withinY && ((x - r.left).abs() <= near || (x - r.right).abs() <= near)) _frame[iy * nx + ix] |= 1;
        if (withinX && ((y - r.top).abs() <= near || (y - r.bottom).abs() <= near)) _frame[iy * nx + ix] |= 2;
      }
    }
  }

  /// Marks the inside of a pod: a wire there (in the gaps between its cards) costs extra, so wires keep to the gutters and the margins.
  void inside(Rect r) {
    for (var iy = (r.top / pitch).ceil(); iy <= (r.bottom / pitch).floor(); iy++) {
      for (var ix = (r.left / pitch).ceil(); ix <= (r.right / pitch).floor(); ix++) {
        if (_in(ix, iy)) _frame[iy * nx + ix] |= 4;
      }
    }
  }

  bool _in(int ix, int iy) => ix >= 0 && iy >= 0 && ix < nx && iy < ny;

  /// The wire from [from] (the tip on a card's right edge) to [to] (the tip on another's left edge), as the corners of its path, or null
  /// when there is no way. Both y are on the grid ([snap]). The cells it takes are then used.
  /// [apart]: no cell right beside another wire's run (12 px clear, never 6) is taken; the caller tries again without it when there is
  /// no way.
  List<Offset>? route(Offset from, Offset to, {bool shared = false, bool apart = false}) {
    final sx = ((from.dx + 3) / pitch).ceil(), sy = _ix(from.dy);
    final gx = ((to.dx - 3) / pitch).floor(), gy = _ix(to.dy);
    if (!_in(sx, sy) || !_in(gx, gy) || _blocked[sy * nx + sx] == 1 || _blocked[gy * nx + gx] == 1) return null;
    final n = nx * ny * 4;
    final cost = Int32List(n)..fillRange(0, n, 1 << 30);
    final parent = Int32List(n)..fillRange(0, n, -1);
    final done = Uint8List(n);
    final heap = _Heap();
    int h(int ix, int iy) => ((ix - gx).abs() + (iy - gy).abs()) * _step;
    final start = (sy * nx + sx) * 4;
    cost[start] = 0;
    heap.push(h(sx, sy), start);
    var goal = -1;
    while (heap.isNotEmpty) {
      final s = heap.pop();
      if (done[s] == 1) continue;
      done[s] = 1;
      final d = s & 3, cell = s >> 2, ix = cell % nx, iy = cell ~/ nx;
      if (ix == gx && iy == gy && d == 0) {
        goal = s;
        break;
      }
      final c = cost[s];
      void go(int to, int add) {
        if (done[to] == 0 && c + add < cost[to]) {
          cost[to] = c + add;
          parent[to] = s;
          heap.push(c + add + h((to >> 2) % nx, (to >> 2) ~/ nx), to);
        }
      }

      // Forward.
      final fx = ix + _dx[d], fy = iy + _dy[d];
      if (_in(fx, fy)) {
        final fc = fy * nx + fx, horizontal = d == 0 || d == 2;
        final occ = _occ[fc], own = horizontal ? 1 : 2, ownShared = horizontal ? 4 : 8;
        // A shared wire may run on a cell another shared wire uses the same way (they make one lane); nothing else may.
        if (_blocked[fc] == 0 && (occ & own) == 0 && ((occ & ownShared) == 0 || shared)) {
          var add = (occ & ownShared) != 0 ? _merge : _step;
          if (shared && fy * pitch < sharedMinY) add += _above;
          if ((occ & ~(own | ownShared)) != 0) add += _cross;
          if ((_frame[fc] & (horizontal ? 2 : 1)) != 0) add += _onFrame;
          if ((_frame[fc] & 4) != 0) add += _inPod;
          // Right beside another wire running the same way.
          for (final o in const [-1, 1]) {
            final bx = horizontal ? fx : fx + o, by = horizontal ? fy + o : fy;
            if (_in(bx, by) && (_occ[by * nx + bx] & (own | ownShared)) != 0) {
              // Right beside a run of its own lane (a shared wire on the cells it merges with) is not "beside".
              if (!(shared && (occ & ownShared) != 0)) add += apart ? 1 << 20 : _beside;
            }
          }
          if (add < 1 << 20) go(fc * 4 + d, add);
        }
      }
      // Turn, where no other wire is.
      if (_occ[cell] == 0 || (shared && (_occ[cell] & 3) == 0)) {
        for (final nd in [(d + 1) & 3, (d + 3) & 3]) {
          go(cell * 4 + nd, _bend);
        }
      }
    }
    if (goal < 0) return null;
    // Back along the parents: the corners, and the cells used.
    final cells = <int>[];
    for (var s = goal; s >= 0; s = parent[s]) {
      cells.add(s);
    }
    final pts = <Offset>[Offset(from.dx, from.dy)];
    for (var i = cells.length - 1; i >= 0; i--) {
      final s = cells[i], cell = s >> 2, d = s & 3;
      final p = Offset((cell % nx) * pitch, (cell ~/ nx) * pitch);
      final horizontal = d == 0 || d == 2;
      final mark = shared ? (horizontal ? 4 : 8) : (horizontal ? 1 : 2);
      _occ[cell] |= mark;
      if (i < cells.length - 1) {
        final prevCell = cells[i + 1] >> 2;
        if (prevCell != cell) {
          _occ[prevCell] |= mark; // the cell it left is part of this run too
        } else {
          // A turn: both ways are used here.
          _occ[cell] |= shared ? 12 : 3;
          pts.add(p);
        }
      }
    }
    pts.add(Offset(to.dx, to.dy));
    return _simplify(pts);
  }

  /// The points with repeated ones and ones in the middle of a straight run taken out.
  static List<Offset> _simplify(List<Offset> pts) {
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
}

/// A min-heap of (priority, value).
class _Heap {
  final _p = <int>[];
  final _v = <int>[];
  bool get isNotEmpty => _p.isNotEmpty;

  void push(int p, int v) {
    _p.add(p);
    _v.add(v);
    var i = _p.length - 1;
    while (i > 0) {
      final up = (i - 1) >> 1;
      if (_p[up] <= _p[i]) break;
      _swap(i, up);
      i = up;
    }
  }

  int pop() {
    final top = _v[0];
    final lp = _p.removeLast(), lv = _v.removeLast();
    if (_p.isNotEmpty) {
      _p[0] = lp;
      _v[0] = lv;
      var i = 0;
      for (;;) {
        final l = 2 * i + 1, r = l + 1;
        var m = i;
        if (l < _p.length && _p[l] < _p[m]) m = l;
        if (r < _p.length && _p[r] < _p[m]) m = r;
        if (m == i) break;
        _swap(i, m);
        i = m;
      }
    }
    return top;
  }

  void _swap(int a, int b) {
    final tp = _p[a], tv = _v[a];
    _p[a] = _p[b];
    _v[a] = _v[b];
    _p[b] = tp;
    _v[b] = tv;
  }
}
