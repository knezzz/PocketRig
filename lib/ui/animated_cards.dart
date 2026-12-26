import 'dart:async';

import 'package:flutter/material.dart';

import '../data/host_store.dart' show isDesktop;
import 'reveal.dart';
import 'theme.dart';

/// A column of keyed cards whose arrivals and departures are animated instead of popping: a new card grows in (size and a fade,
/// [kMotion] on [kEaseOut]), one that goes folds away (size and a fade, [kMotionOut], decelerating) and the cards around it move with it,
/// so nothing jumps. Interruptible: a card that comes back while it leaves grows again from where it is. The first cards are simply there
/// (history); with reduced motion everything is instant.
class AnimatedCards extends StatefulWidget {
  const AnimatedCards({super.key, required this.cards});

  /// (key, card) in order; the key identifies a card across updates.
  final List<(String, Widget)> cards;

  @override
  State<AnimatedCards> createState() => _AnimatedCardsState();
}

class _Entry {
  _Entry(this.key, this.child, this.open);
  final String key;
  Widget child;
  bool open;
}

class _AnimatedCardsState extends State<AnimatedCards> {
  late final List<_Entry> _entries = [for (final (k, c) in widget.cards) _Entry(k, c, true)];
  Timer? _prune;

  @override
  void didUpdateWidget(AnimatedCards old) {
    super.didUpdateWidget(old);
    final byKey = {for (final e in _entries) e.key: e};
    final next = <_Entry>[];
    final arrived = <_Entry>[];
    for (final (k, c) in widget.cards) {
      final e = byKey[k];
      if (e == null) {
        final fresh = _Entry(k, c, false);
        arrived.add(fresh);
        next.add(fresh);
      } else {
        e
          ..child = c
          ..open = true;
        next.add(e);
      }
    }
    // A card that is gone stays where it was, after the card that came before it, until it has folded away.
    final keep = {for (final e in next) e.key};
    var after = -1;
    for (final e in _entries) {
      if (keep.contains(e.key)) {
        after = next.indexOf(e);
      } else {
        e.open = false;
        next.insert(after + 1, e);
        after++;
      }
    }
    _entries
      ..clear()
      ..addAll(next);
    if (arrived.isNotEmpty) {
      // They are built shut, then open the frame after: the entrance.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          for (final e in arrived) {
            e.open = true;
          }
        });
      });
    }
    if (_entries.any((e) => !e.open)) {
      _prune?.cancel();
      _prune = Timer(const Duration(milliseconds: 700), () {
        if (mounted) setState(() => _entries.removeWhere((e) => !e.open && !widget.cards.any((c) => c.$1 == e.key)));
      });
    }
  }

  @override
  void dispose() {
    _prune?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        // A wide Mac window: two cards across from 1100, three from 1600 (each at least 420), row by row.
        final cols = !isDesktop ? 1 : (box.maxWidth >= 1600 ? 3 : (box.maxWidth >= 1100 ? 2 : 1));
        final cell = (box.maxWidth - 12 * (cols - 1)) / cols;
        final cards = [
        for (final e in _entries)
          Reveal(
            key: ValueKey(e.key),
            open: e.open,
            outDuration: kMotionOut,
            // A card that is leaving takes no taps: a second click on its Allow would answer the agent's NEXT prompt.
            child: IgnorePointer(
              ignoring: !e.open,
              child: AnimatedOpacity(
                opacity: e.open ? 1 : 0,
                duration: motionOf(context, e.open ? kMotion : kMotionOut),
                curve: e.open ? kEaseOut : kEaseOut.flipped,
                child: e.child,
              ),
            ),
          ),
        ];
        if (cols == 1) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: cards);
        return Wrap(spacing: 12, children: [for (final c in cards) SizedBox(width: cell, child: c)]);
      });
}
