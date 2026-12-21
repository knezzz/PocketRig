import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;

import '../data/host_store.dart' show isDesktop;
import 'steady_text.dart';
import 'theme.dart';

/// Plain text tabs on a hairline, the selected one in ink with an underline: the rig page's views and the agent
/// panel's Info / Files / Images. Scrolls sideways when the tabs don't fit.
class TabStrip<T> extends StatefulWidget {
  const TabStrip({
    super.key,
    required this.values,
    required this.labels,
    required this.selected,
    required this.onChanged,
    this.semanticLabel,
    this.flush = false,
    this.hairline = true,
    this.reorder,
    this.leading,
    this.spoken,
    this.tabPadding = 14,
    this.labelSize,
    this.inset = 0,
  });

  /// The labels' size: a 320 phone's six tabs take 13.
  final double? labelSize;

  /// Space before the first tab and after the last, inside the scroll, so a full-width strip's line still runs edge to edge.
  final double inset;

  /// Space each side of a tab's label: the Mac dock's 10 fits its four built-in tabs in its 320.
  final double tabPadding;

  final List<T> values;
  final List<String> labels;
  final T selected;
  final ValueChanged<T> onChanged;
  final String? semanticLabel;

  /// The first tab has no padding before its label, so the label (and its underline) start at the page's margin.
  final bool flush;

  /// False under a [PageHeader.endsWithTabs]: the header's border is the line.
  final bool hairline;

  /// The last [count] tabs can be moved among themselves: dragged with a mouse, long-pressed and dragged with a finger.
  /// [move] gets both places counted from the first of them.
  final ({int count, void Function(int from, int to) move})? reorder;

  /// A mark before a tab's label (the board's Waiting triangle), by position; null for none.
  final List<Widget?>? leading;

  /// What a screen reader hears for a tab, by position, when it says more than the label ("Questions, 25, 1 waiting for
  /// you"); null for the label.
  final List<String?>? spoken;

  static const height = 40.0;

  @override
  State<TabStrip<T>> createState() => _TabStripState<T>();
}

class _TabStripState<T> extends State<TabStrip<T>> {
  final _scroll = ScrollController();
  final _keys = <GlobalKey>[];
  // Tabs hidden past the left / right edge, and whether the strip scrolls at all: when it does, a 20 px slot at each end
  // (a chevron on the edge it goes on past) keeps the mark off the labels.
  bool _before = false, _after = false;

  @override
  void initState() {
    super.initState();
    _toSelected(animate: false);
  }

  @override
  void didUpdateWidget(TabStrip<T> old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected) _toSelected(animate: true);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Scrolls the selected tab into view, so a pick (or a tab added later) is never hidden: only as far as it needs (a tab
  /// already in view leaves the strip at its start), and a tab cut by the left edge is scrolled out whole when the
  /// selected one still fits, so no sliver of a label shows beside the slot.
  void _toSelected({required bool animate}) => WidgetsBinding.instance.addPostFrameCallback((_) {
        final i = widget.values.indexOf(widget.selected);
        if (!mounted || i < 0 || i >= _keys.length || !_scroll.hasClients) return;
        final view = _scroll.position.context.storageContext.findRenderObject();
        if (view is! RenderBox) return;
        final at = _scroll.position.pixels, room = _scroll.position.viewportDimension;
        final spans = <(double, double)>[];
        for (final key in _keys.take(widget.values.length)) {
          final box = key.currentContext?.findRenderObject();
          if (box is! RenderBox || !box.hasSize) return;
          final left = box.localToGlobal(Offset.zero, ancestor: view).dx + at;
          spans.add((left, left + box.size.width));
        }
        var to = at;
        if (spans[i].$2 > to + room) to = spans[i].$2 - room;
        if (spans[i].$1 < to) to = spans[i].$1;
        for (var j = 0; j < i; j++) {
          if (spans[j].$1 < to && to < spans[j].$2 && spans[j].$2 <= spans[i].$1) to = spans[j].$2;
        }
        to = to.clamp(0.0, _scroll.position.maxScrollExtent);
        if (to == at) return;
        if (animate) {
          _scroll.animateTo(to, duration: motionOf(context), curve: kEaseOut);
        } else {
          _scroll.jumpTo(to);
        }
      });

  bool _edges(ScrollMetrics m) {
    final before = m.pixels > 1, after = m.pixels < m.maxScrollExtent - 1;
    if (before == _before && after == _after) return false;
    // After this frame: the metrics arrive while the strip is laid out.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(() {
          _before = before;
          _after = after;
        });
      }
    });
    return false;
  }

  /// Scrolls the strip most of its width one way: how a mouse reaches a tab past the edge (a wheel does not scroll sideways).
  void _page({required bool right}) {
    final p = _scroll.position;
    final to = (p.pixels + (right ? 1 : -1) * p.viewportDimension * 0.8).clamp(0.0, p.maxScrollExtent);
    _scroll.animateTo(to, duration: motionOf(context), curve: kEaseOut);
  }

  /// The chevron at one end, faded over the tabs: a tap scrolls that way. Its hit area is 44 wide.
  Widget _chevron(Color mark, Color ground, {required bool right}) => Positioned(
        left: right ? null : 0,
        right: right ? 0 : null,
        top: 0,
        bottom: 0,
        width: 44,
        child: Semantics(
          button: true,
          label: right ? 'More tabs' : 'Earlier tabs',
          excludeSemantics: true,
          onTap: () => _page(right: right),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _page(right: right),
              child: Align(
                alignment: right ? Alignment.centerRight : Alignment.centerLeft,
                // Over the tabs, not beside them: the first tab starts at the margin and the last ends at it, and a tab cut by the
                // edge fades into the page ground under the chevron.
                child: Container(
                  width: 28,
                  alignment: right ? Alignment.centerRight : Alignment.centerLeft,
                  decoration: BoxDecoration(
                      gradient: LinearGradient(
                          begin: right ? Alignment.centerRight : Alignment.centerLeft,
                          end: right ? Alignment.centerLeft : Alignment.centerRight,
                          colors: [ground, ground.withValues(alpha: 0)],
                          stops: const [0.5, 1])),
                  child: Icon(right ? Icons.chevron_right : Icons.chevron_left,
                      key: ValueKey(right ? 'tabs-more-after' : 'tabs-more-before'), size: 16, color: mark),
                ),
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    while (_keys.length < widget.values.length) {
      _keys.add(GlobalKey());
    }
    return Semantics(
      label: widget.semanticLabel,
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(border: widget.hairline ? Border(bottom: BorderSide(color: k.divider)) : null),
        child: SizedBox(
          height: TabStrip.height,
          child: Stack(children: [
              Row(children: [
                Expanded(
                  child: NotificationListener<ScrollMetricsNotification>(
                    onNotification: (n) => _edges(n.metrics),
                    child: NotificationListener<ScrollNotification>(
                      onNotification: (n) => _edges(n.metrics),
                      // Every tab is built (a lazy list leaves a far selected tab with no context to scroll to).
                      child: SingleChildScrollView(
                        controller: _scroll,
                        scrollDirection: Axis.horizontal,
                        padding: EdgeInsets.symmetric(horizontal: widget.inset),
                        child: Row(children: [
                          for (var i = 0; i < widget.values.length; i++) KeyedSubtree(key: _keys[i], child: _place(context, k, i)),
                        ]),
                      ),
                    ),
                  ),
                ),
              ]),
              if (_before) _chevron(k.muted, k.ground, right: false),
              if (_after) _chevron(k.muted, k.ground, right: true),
            ]),
        ),
      ),
    );
  }

  /// Tab [i], with its drag and drop when it is one that moves.
  Widget _place(BuildContext context, Tokens k, int i) {
    final label = widget.labels[i];
    void tap() => widget.onChanged(widget.values[i]);
    final r = widget.reorder;
    final at = r == null ? -1 : i - (widget.values.length - r.count);
    final lead = widget.leading != null && i < widget.leading!.length ? widget.leading![i] : null;
    final spoken = widget.spoken != null && i < widget.spoken!.length ? widget.spoken![i] : null;
    if (r == null || r.count < 2 || at < 0) {
      return _tab(context, k, label, widget.values[i] == widget.selected, tap, flush: widget.flush && i == 0, lead: lead, spoken: spoken);
    }
    final tab = _tab(context, k, label, widget.values[i] == widget.selected, tap, flush: widget.flush && i == 0, spoken: spoken, actions: {
      if (at > 0) const CustomSemanticsAction(label: 'Move earlier'): () => r.move(at, at - 1),
      if (at < r.count - 1) const CustomSemanticsAction(label: 'Move later'): () => r.move(at, at + 1),
    });
    final data = (strip: this, at: at);
    final feedback = Material(
      color: k.fill,
      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10), child: Text(label, style: TextStyle(fontSize: kText, color: k.ink))),
    );
    final faded = Opacity(opacity: 0.4, child: tab);
    return DragTarget<({State strip, int at})>(
      onWillAcceptWithDetails: (d) => d.data.strip == this,
      // A mouse click that slipped a pixel or two is a drag onto itself: it still opens the tab.
      onAcceptWithDetails: (d) => d.data.at == at ? tap() : r.move(d.data.at, at),
      builder: (context, over, _) => ColoredBox(
        color: over.any((d) => d != null && d.at != at) ? k.fill : Colors.transparent,
        child: isDesktop
            ? Draggable(data: data, feedback: feedback, childWhenDragging: faded, child: tab)
            : LongPressDraggable(data: data, feedback: feedback, childWhenDragging: faded, child: tab),
      ),
    );
  }

  Widget _tab(BuildContext context, Tokens k, String label, bool on, VoidCallback tap,
          {bool flush = false, Map<CustomSemanticsAction, VoidCallback>? actions, Widget? lead, String? spoken}) =>
      Semantics(
        label: spoken ?? (actions == null ? null : label),
        customSemanticsActions: actions,
        selected: on,
        button: true,
        inMutuallyExclusiveGroup: true,
        onTap: tap,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: tap,
          child: AnimatedContainer(
            duration: motionOf(context, kMotionFlip),
            curve: kEaseOut,
            padding: EdgeInsets.only(left: flush ? 0 : widget.tabPadding, right: widget.tabPadding),
            alignment: Alignment.center,
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: on ? k.ink : Colors.transparent, width: 2))),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (lead != null) ...[lead, const SizedBox(width: 6)],
              SteadyText(label, bold: on, style: TextStyle(fontSize: widget.labelSize ?? kText, color: on ? k.ink : k.muted)),
            ]),
          ),
        ),
      );
}
