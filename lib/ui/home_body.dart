import 'package:flutter/material.dart';

import 'project_tile.dart';
import 'status_shape.dart';
import 'theme.dart';

/// One agent at work: what it is doing, who and where, how long.
class WorkingRow {
  const WorkingRow({required this.title, required this.sub, required this.onTap, this.age});
  final String title, sub;
  final String? age;
  final VoidCallback onTap;
}

/// The Mac Home's "Working now": a card of the agents that are mid-turn, newest work first, at most [max] (then "+ N more").
class WorkingNowCard extends StatelessWidget {
  const WorkingNowCard({super.key, required this.rows, required this.onSeeAll, this.max = 8});
  final List<WorkingRow> rows;
  final VoidCallback onSeeAll;
  final int max;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final shown = rows.take(max).toList();
    return Semantics(
      container: true,
      label: 'Working now',
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: k.surface, border: Border.all(color: k.border), borderRadius: BorderRadius.circular(kRadius)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.only(left: 20, right: 8),
            child: Row(children: [
              Expanded(child: Text('Working now', style: TextStyle(fontFamily: fontText, fontSize: 15, fontWeight: FontWeight.w600, color: k.ink))),
              TextButton(style: TextButton.styleFrom(minimumSize: const Size(44, 44)), onPressed: onSeeAll, child: const Text('See all')),
            ]),
          ),
          for (final r in shown) _WorkRow(r),
          if (rows.length > max)
            Container(
              decoration: BoxDecoration(border: Border(top: BorderSide(color: k.border))),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: Text('+ ${rows.length - max} more working', style: TextStyle(fontSize: kSmall, color: k.muted)),
            ),
        ]),
      ),
    );
  }
}

class _WorkRow extends StatelessWidget {
  const _WorkRow(this.r);
  final WorkingRow r;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return Semantics(
      button: true,
      label: '${r.title}, ${r.sub}',
      excludeSemantics: true,
      onTap: r.onTap,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: r.onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 60),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: k.border))),
            child: Row(children: [
              const StatusShape(Status.working, size: 18),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w500, color: k.ink)),
                  Text(r.sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kSmall, color: k.muted)),
                ]),
              ),
              if (r.age != null) ...[const SizedBox(width: 12), Text(r.age!, style: TextStyle(fontSize: kSmall, color: k.muted))],
            ]),
          ),
        ),
      ),
    );
  }
}

/// A project on the Mac Home: its tile, name and one line ("2 teams · 1 working"); amber with the line when something needs you.
class ProjectCard extends StatelessWidget {
  const ProjectCard({super.key, required this.name, required this.line, required this.onTap, this.needsYou = false, this.gone = false});
  final String name, line;
  final bool needsYou, gone;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return Semantics(
      button: true,
      label: '$name, $line',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: k.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius), side: BorderSide(color: needsYou ? k.waitLine : k.border)),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(kRadius),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              ProjectTile(name, size: 40, gone: gone),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: k.ink)),
                  Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kSmall, color: needsYou ? k.wait : k.muted)),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The Projects section: a row of [ProjectCard]s, three across, wrapping.
class ProjectCards extends StatelessWidget {
  const ProjectCards({super.key, required this.cards});
  final List<ProjectCard> cards;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text('Projects', style: TextStyle(fontFamily: fontText, fontSize: 15, fontWeight: FontWeight.w600, color: k.ink)),
      ),
      LayoutBuilder(builder: (context, box) {
        final w = (box.maxWidth - 32) / 3;
        return Wrap(spacing: 16, runSpacing: 16, children: [for (final c in cards) SizedBox(width: w, child: c)]);
      }),
    ]);
  }
}
