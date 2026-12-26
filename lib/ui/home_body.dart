import 'package:flutter/material.dart';

import '../models.dart' show Host;
import 'project_tile.dart';
import 'status_shape.dart';
import 'theme.dart';

/// The heading of a Home section (Working now, Projects, Reminders): 15 bold ink.
TextStyle homeHeadingStyle(Tokens k) => TextStyle(fontFamily: fontText, fontSize: 15, fontWeight: FontWeight.w600, color: k.ink);

/// One agent at work: what it is doing, who and where, how long.
class WorkingRow {
  const WorkingRow({required this.title, required this.sub, required this.onTap, this.age});
  final String title, sub;
  final String? age;
  final VoidCallback onTap;
}

/// The Mac Home's "Working now": a card of the agents that are mid-turn, newest work first, at most [max] (then "+ N more").
class WorkingNowCard extends StatefulWidget {
  const WorkingNowCard({super.key, required this.rows, this.max = 8});
  final List<WorkingRow> rows;
  final int max;

  @override
  State<WorkingNowCard> createState() => _WorkingNowCardState();
}

class _WorkingNowCardState extends State<WorkingNowCard> {
  // 'See all' opens the card in place to every working agent; there is no page behind it.
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final rows = widget.rows, max = widget.max;
    final shown = _all ? rows : rows.take(max).toList();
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
              Expanded(child: Text('Working now', style: homeHeadingStyle(k))),
              if (rows.length > max) TextButton(style: TextButton.styleFrom(minimumSize: const Size(44, 44)), onPressed: () => setState(() => _all = !_all), child: Text(_all ? 'Show less' : 'See all')),
            ]),
          ),
          for (final r in shown) _WorkRow(r),
          if (!_all && rows.length > max)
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
  const ProjectCard({super.key, required this.name, required this.line, required this.onTap, this.needsYou = false, this.gone = false, this.host, this.path});
  final String name, line;
  final Host? host;
  final String? path;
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
              ProjectTile(name, size: 40, gone: gone, host: host, path: path),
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
        child: Text('Projects', style: homeHeadingStyle(k)),
      ),
      LayoutBuilder(builder: (context, box) {
        final w = (box.maxWidth - 32) / 3;
        return Wrap(spacing: 16, runSpacing: 16, children: [for (final c in cards) SizedBox(width: w, child: c)]);
      }),
    ]);
  }
}

/// A row of the phone Home's project card: 48 high, its mark (team grid, agent logo, shell icon), the name in its status colour and
/// one status icon at the right.
class HomeRow extends StatelessWidget {
  const HomeRow({super.key, required this.leading, required this.name, required this.color, required this.status, required this.onTap, this.last = false});
  final Widget leading;
  final String name;
  final Color color;
  final Status status;

  /// Overrides the status icon's colour (a running shell is blue).
  final bool last;
  final VoidCallback onTap;

  HomeRow asLast() => HomeRow(leading: leading, name: name, color: color, status: status, last: true, onTap: onTap);

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return Semantics(
      button: true,
      label: '$name, ${status.label}',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.only(left: 20, right: 16),
            decoration: BoxDecoration(border: last ? null : Border(bottom: BorderSide(color: k.border))),
            child: Row(children: [
              SizedBox(width: 20, child: Center(child: leading)),
              const SizedBox(width: 10),
              Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kText, color: color))),
              const SizedBox(width: 10),
              StatusShape(status, size: 18),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The phone Home's project: a card with the project's tile and name, then its [rows] (teams, agents outside a team, shells).
class PhoneProjectCard extends StatelessWidget {
  const PhoneProjectCard({super.key, required this.name, required this.gone, required this.rows, required this.onTap, required this.onMore, this.host, this.path});
  final String name;
  final Host? host;
  final String? path;
  final bool gone;
  final List<Widget> rows;
  final VoidCallback onTap, onMore;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: k.surface, border: Border.all(color: k.border), borderRadius: BorderRadius.circular(kRadius)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          button: true,
          label: name,
          excludeSemantics: true,
          onTap: onTap,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onTap,
              child: Container(
                constraints: const BoxConstraints(minHeight: 52),
                padding: const EdgeInsets.only(left: 16, right: 4),
                decoration: BoxDecoration(border: rows.isEmpty ? null : Border(bottom: BorderSide(color: k.border))),
                child: Row(children: [
                  ProjectTile(name, size: 28, gone: gone, host: host, path: path),
                  const SizedBox(width: 12),
                  Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: k.ink))),
                  IconButton(tooltip: 'Actions for $name', onPressed: onMore, icon: Icon(Icons.more_horiz, size: 20, color: k.muted)),
                ]),
              ),
            ),
          ),
        ),
        ...rows,
      ]),
    );
  }
}
