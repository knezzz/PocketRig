import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../data/host_store.dart' show isDesktop;
import 'kit.dart' show SectionLabel;

/// The widest a page body gets on a big window; headers and tab strips stay full width.
const pageColumnWidth = 880.0;

/// Centres a page's body in a column of [pageColumnWidth] when the window is wider, so cards don't stretch across a
/// desktop window. On a phone it is the child, unchanged. The mouse wheel scrolls the page over the empty side margins
/// too.
class PageColumn extends StatelessWidget {
  const PageColumn({super.key, required this.child, this.maxWidth = pageColumnWidth, this.alignment = Alignment.topCenter});
  final Widget child;

  /// Where the column sits when the window is wider: the rig page's body starts at the header's left edge.
  final Alignment alignment;

  /// Wider than the usual column for a page that uses the width (the rig's graph).
  final double maxWidth;

  /// The first vertical scroll view under [ro] that is on screen (an IndexedStack's other tabs are skipped).
  static RenderViewportBase? _viewport(RenderObject ro) {
    if (ro is RenderViewportBase && ro.axis == Axis.vertical) return ro;
    RenderViewportBase? found;
    ro.visitChildrenForSemantics((c) => found ??= _viewport(c));
    return found;
  }

  void _wheel(BuildContext context, PointerScrollEvent e) {
    final ro = context.findRenderObject();
    final pos = ro == null ? null : _viewport(ro)?.offset;
    if (pos is ScrollPosition) pos.pointerScroll(e.scrollDelta.dy);
  }

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.translucent,
        // Registered after the list's own handler: over the column the list wins, over a margin this one does.
        onPointerSignal: (e) {
          if (e is PointerScrollEvent) {
            GestureBinding.instance.pointerSignalResolver.register(e, (e) => _wheel(context, e as PointerScrollEvent));
          }
        },
        child: Align(
          alignment: alignment,
          child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth), child: child),
        ),
      );
}

/// A page's body: the whole pane to the gutter on the Mac, a [PageColumn] on the phone (and in a narrow test window).
Widget pageBody(Widget child, {Alignment alignment = Alignment.topCenter}) =>
    isDesktop ? child : PageColumn(alignment: alignment, child: child);

/// The Mac's page rule: the page fills the window (32 px margins, no max width); its cards flow row by row in 1, 2 or 3 columns
/// (under 900, 900 to 1399, 1400 and up) with a 16 px gap, never narrower than 360. A [FullRow] card takes the whole row. On a
/// phone it is a plain column.
const pageGap = 16.0;

/// The Mac page's side margin (32), 24 above; the phone keeps its own.
const pageMargin = 32.0;

/// A page's old width cap: none on the Mac (it fills the window), as it was on the phone.
double capWidth(double phone) => isDesktop ? double.infinity : phone;
int pageColumns(double w) => w < 900 ? 1 : (w < 1400 ? 2 : 3);

/// A card of a [PageGrid] that spans the full row (a list of wide rows, a long command, a reply field).
class FullRow extends StatelessWidget {
  const FullRow({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => child;
}

class PageGrid extends StatelessWidget {
  const PageGrid({super.key, required this.children, this.gap = pageGap});
  final List<Widget> children;
  final double gap;

  @override
  Widget build(BuildContext context) {
    if (!isDesktop) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final c in children) c]);
    return LayoutBuilder(builder: (context, box) {
      final cols = pageColumns(box.maxWidth);
      return _Masonry(columns: cols, gap: gap, fullRows: [for (final c in children) c is FullRow], children: children);
    });
  }
}

class _Masonry extends MultiChildRenderObjectWidget {
  const _Masonry({required this.columns, required this.gap, required this.fullRows, required super.children});
  final int columns;
  final double gap;
  final List<bool> fullRows;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMasonry(columns, gap, fullRows);

  @override
  void updateRenderObject(BuildContext context, _RenderMasonry ro) => ro
    ..columns = columns
    ..gap = gap
    ..fullRows = fullRows;
}

class _MasonryData extends ContainerBoxParentData<RenderBox> {}

/// Each card goes in the shortest column so far (the columns end near the same height); a [FullRow] goes under all of them.
class _RenderMasonry extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _MasonryData>, RenderBoxContainerDefaultsMixin<RenderBox, _MasonryData> {
  _RenderMasonry(this._columns, this._gap, this._fullRows);
  int _columns;
  double _gap;
  List<bool> _fullRows;

  set columns(int v) {
    if (_columns == v) return;
    _columns = v;
    markNeedsLayout();
  }

  set gap(double v) {
    if (_gap == v) return;
    _gap = v;
    markNeedsLayout();
  }

  set fullRows(List<bool> v) => _fullRows = v; // follows the children, which mark layout themselves

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _MasonryData) child.parentData = _MasonryData();
  }

  @override
  void performLayout() {
    final w = constraints.maxWidth, cell = (w - _gap * (_columns - 1)) / _columns;
    final heights = List<double>.filled(_columns, 0);
    double top = 0; // below the last full row
    var i = 0;
    for (var c = firstChild; c != null; c = childAfter(c), i++) {
      final data = c.parentData! as _MasonryData;
      if (i < _fullRows.length && _fullRows[i]) {
        final y = heights.reduce((a, b) => a > b ? a : b);
        c.layout(BoxConstraints.tightFor(width: w), parentUsesSize: true);
        data.offset = Offset(0, (y > top ? y : top) + (y > 0 || top > 0 ? _gap : 0));
        top = data.offset.dy + c.size.height;
        for (var k = 0; k < _columns; k++) {
          heights[k] = top;
        }
        continue;
      }
      var col = 0;
      for (var k = 1; k < _columns; k++) {
        if (heights[k] < heights[col]) col = k;
      }
      c.layout(BoxConstraints.tightFor(width: cell), parentUsesSize: true);
      data.offset = Offset(col * (cell + _gap), heights[col] + (heights[col] > 0 ? _gap : 0));
      heights[col] = data.offset.dy + c.size.height;
    }
    size = constraints.constrain(Size(w, heights.reduce((a, b) => a > b ? a : b)));
  }

  @override
  double computeMinIntrinsicHeight(double width) => 0;
  @override
  double computeMaxIntrinsicHeight(double width) => 0;

  @override
  Size computeDryLayout(BoxConstraints constraints) => Size(constraints.maxWidth, 0);

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => defaultHitTestChildren(result, position: position);
}

/// A Mac page's scroll padding: 32 at the sides, 24 above. The phone keeps its 20 and its own top.
EdgeInsets pagePadding({double top = 12, double bottom = 28}) =>
    isDesktop ? EdgeInsets.fromLTRB(pageMargin, 24, pageMargin, bottom) : EdgeInsets.fromLTRB(20, top, 20, bottom);

/// A page made of sections, each a [SectionLabel] and what follows it: on a wide Mac window the sections sit in two columns
/// (row by row: the first left, the second right, ...); otherwise they are one column, as given.
class SectionGrid extends StatelessWidget {
  const SectionGrid({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    Widget column(List<Widget> c) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: c);
    if (!isDesktop) return column(children);
    return LayoutBuilder(builder: (context, box) {
      if (box.maxWidth < 900) return column(children);
      final groups = <List<Widget>>[[]];
      for (final c in children) {
        if (c is SectionLabel && groups.last.isNotEmpty) groups.add([]);
        groups.last.add(c);
      }
      final left = <Widget>[], right = <Widget>[];
      for (final (i, g) in groups.indexed) {
        (i.isEven ? left : right).addAll(g);
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: column(left)),
        const SizedBox(width: pageGap),
        Expanded(child: column(right)),
      ]);
    });
  }
}
