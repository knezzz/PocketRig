import 'package:flutter/material.dart';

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
  });

  final List<T> values;
  final List<String> labels;
  final T selected;
  final ValueChanged<T> onChanged;
  final String? semanticLabel;

  /// The first tab has no padding before its label, so the label (and its underline) start at the page's margin.
  final bool flush;

  /// False under a [PageHeader.endsWithTabs]: the header's border is the line.
  final bool hairline;

  static const height = 40.0;

  @override
  State<TabStrip<T>> createState() => _TabStripState<T>();
}

class _TabStripState<T> extends State<TabStrip<T>> {
  final _scroll = ScrollController();
  final _keys = <GlobalKey>[];
  // Tabs hidden past the left / right edge: a fade there says the strip goes on.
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

  /// Scrolls the selected tab into view, so a pick (or a tab added later) is never hidden.
  void _toSelected({required bool animate}) => WidgetsBinding.instance.addPostFrameCallback((_) {
        final i = widget.values.indexOf(widget.selected);
        if (!mounted || i < 0 || i >= _keys.length) return;
        final c = _keys[i].currentContext;
        if (c == null) return;
        Scrollable.ensureVisible(c, duration: animate ? motionOf(context) : Duration.zero, curve: kEaseOut);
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

  Widget _fade(Color ground, {required bool right}) => Positioned(
        key: ValueKey(right ? 'tabs-more-after' : 'tabs-more-before'),
        top: 0,
        bottom: 0,
        left: right ? null : 0,
        right: right ? 0 : null,
        width: 28,
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: right ? Alignment.centerLeft : Alignment.centerRight,
                end: right ? Alignment.centerRight : Alignment.centerLeft,
                colors: [ground.withValues(alpha: 0), ground],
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
    final ground = Theme.of(context).scaffoldBackgroundColor;
    return Semantics(
      label: widget.semanticLabel,
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(border: widget.hairline ? Border(bottom: BorderSide(color: k.divider)) : null),
        child: SizedBox(
          height: TabStrip.height,
          child: Stack(children: [
            NotificationListener<ScrollMetricsNotification>(
              onNotification: (n) => _edges(n.metrics),
              child: NotificationListener<ScrollNotification>(
                onNotification: (n) => _edges(n.metrics),
                child: ListView(controller: _scroll, scrollDirection: Axis.horizontal, children: [
                  for (var i = 0; i < widget.values.length; i++)
                    KeyedSubtree(
                      key: _keys[i],
                      child: _tab(context, k, widget.labels[i], widget.values[i] == widget.selected,
                          () => widget.onChanged(widget.values[i]),
                          flush: widget.flush && i == 0),
                    ),
                ]),
              ),
            ),
            if (_before) _fade(ground, right: false),
            if (_after) _fade(ground, right: true),
          ]),
        ),
      ),
    );
  }

  Widget _tab(BuildContext context, Tokens k, String label, bool on, VoidCallback tap, {bool flush = false}) => Semantics(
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
            padding: EdgeInsets.only(left: flush ? 0 : 14, right: 14),
            alignment: Alignment.center,
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: on ? k.ink : Colors.transparent, width: 2))),
            child: Text(label,
                maxLines: 1,
                style: TextStyle(fontSize: 13, fontWeight: on ? FontWeight.w600 : FontWeight.w400, color: on ? k.ink : k.muted)),
          ),
        ),
      );
}
