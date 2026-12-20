import 'main_agent.dart' show MainMarkOfSeat;
import 'questions_tab.dart' show statusOf;
import 'package:flutter/material.dart';

import '../data/fleet.dart';
import '../models.dart';
import 'chat_screen.dart';
import 'common.dart';
import 'desktop_shell.dart';
import 'kit.dart';
import 'rig/seats_tab.dart' show askLine, seatTask;
import 'theme.dart';
import 'progress_bar.dart' show ContextBar;
import 'status_shape.dart';
import 'worktree_chip.dart';
import 'usage_strip.dart' show contextColor, contextWeight;

export 'project_tally.dart' show RigCountLine, SeatTally, rigCountWords;

/// The look of an agent row: its runtime's logo, name, what it's doing, and its status mark at the right. Filled and marked
/// "read only" when you can only watch (no tmux to type into).
/// Left padding of a rig agent's row inside its seat list (see the seat list's own inset).
const double _seatIndent = 34;

class _Leaf extends StatelessWidget {
  const _Leaf({
    required this.runtime,
    required this.title,
    this.mark,
    required this.meta,
    required this.status,
    required this.onTap,
    this.readOnly = false,
    this.contextUsed,
    this.said,
    this.rightBar = false,
    this.age,
    this.branch,
  });
  final String? runtime;
  final String title;

  /// After the title: the main agent's star.
  final Widget? mark;
  final String meta;
  final Status status;
  final VoidCallback onTap;
  final bool readOnly;

  /// Percent of the context window used: a thin bar under the text, no label.
  final double? contextUsed;

  /// What the agent last said or did ("EDIT lib/ui/kit.dart"), muted, in place of the state words on the second line.
  final String? said;

  /// The worktree chip after the name: set only when it differs from the rig's.
  final String? branch;

  /// The [age], a 64dp context bar and its % at the end of the first line, so bars compare across rows at any width and
  /// the second line keeps the full width; off, the bar is the row's full-width underline.
  final bool rightBar;
  final String? age;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final ctx = contextUsed;
    final row = RowTile(
      minHeight: 44,
      // A rig's agent is indented one step: its robot (with the hub badge) starts under the rig's name.
      padding: const EdgeInsets.fromLTRB(_seatIndent, 6, 16, 6),
      leading: StatusIcon.agent(runtime: runtime),
      openLabel:
          '$title, ${status.label}${meta.isEmpty ? '' : ', $meta'}${ctx == null ? '' : ', context ${ctx.round()} percent used'}${readOnly ? ', read only' : ''}',
      onTap: onTap,
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (readOnly) ...[
          Container(
              height: 22,
              padding: const EdgeInsets.symmetric(horizontal: 7),
              decoration: BoxDecoration(
                border: Border.all(color: k.border),
                borderRadius: BorderRadius.circular(kRadius),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.visibility_outlined, size: 12, color: k.muted),
                const SizedBox(width: 4),
                Text('read only', style: TextStyle(fontSize: kSmall, color: k.muted)),
              ]),
            ),
          const SizedBox(width: 8),
        ],
        StatusShape(status, size: 14),
      ]),
      child: SizedBox(
        width: double.infinity,
        child: Stack(clipBehavior: Clip.none, children: [
          Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Expanded(
                child: Row(children: [
                  Flexible(
                    child: Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: readOnly ? k.muted : k.ink)),
                  ),
                  if (mark != null) mark!,
                  if (branch != null) ...[const SizedBox(width: 6), Flexible(child: WorktreeChip(branch!))],
                ]),
              ),
              // The age, a 64dp bar and its % at the end of the first line, so the second line runs the row's full width.
              if (rightBar && !readOnly) ...[
                const SizedBox(width: 8),
                // A fixed column for the age, so every bar starts at one x.
                SizedBox(
                    width: 30,
                    child: Text(age ?? '', textAlign: TextAlign.right, style: metaText(context, color: k.muted))),
                const SizedBox(width: 8),
                // A seat with no context reading keeps the column's width, so every row's bar and % line up.
                ExcludeSemantics(child: SizedBox(width: 64, child: ctx == null ? null : ContextBar(ctx, height: 3, base: k.muted, label: false))),
                const SizedBox(width: 6),
                ExcludeSemantics(
                  child: SizedBox(
                    width: 30,
                    child: ctx == null ? null : Text('${ctx.round()}%',
                        textAlign: TextAlign.right,
                        style: metaText(context, color: contextColor(ctx, k))
                            .copyWith(fontWeight: contextWeight(ctx), fontFeatures: const [FontFeature.tabularFigures()])),
                  ),
                ),
              ],
            ]),
            if (said != null || meta.isNotEmpty)
              Text(said ?? meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: kSmall, color: k.muted)),
          ]),
          // The graph node's bar, in the row's bottom padding so the row keeps its height.
          if (ctx != null && !rightBar)
            Positioned(
              key: const ValueKey('context-bar'),
              left: 0,
              right: 0,
              bottom: -5,
              child: ContextBar(ctx, height: 3, base: k.muted, label: false),
            ),
        ]),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: readOnly
          ? CustomPaint(
              foregroundPainter: DashedBorder(k.border, radius: kRadius, width: 1),
              child: Material(
                color: k.fill,
                borderRadius: BorderRadius.circular(kRadius),
                clipBehavior: Clip.antiAlias,
                child: row,
              ),
            )
          : Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(kRadius),
              clipBehavior: Clip.antiAlias,
              child: row,
            ),
    );
  }
}

/// A rig's agent: opens its chat (Claude Code) or terminal.
class SeatLeaf extends StatelessWidget {
  const SeatLeaf(
      {super.key, required this.host, required this.rigName, required this.seat, this.said, this.rightBar = false, this.branch});
  final Host host;
  final String rigName;
  final Seat seat;

  /// See [_Leaf.said] and [_Leaf.rightBar].
  final String? said;
  final bool rightBar;

  /// See [_Leaf.branch].
  final String? branch;

  // Rebuilt by the minute tick, so its "Nm ago" ages on a quiet screen.
  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: minuteTick, builder: (context, _) => _build(context));

  Widget _build(BuildContext context) {
    final s = seat;
    final what = usageLimitLine(s) ??
        switch (s.state) {
          SeatState.needsYou => askLine(s), // what it wants: the triangle already says it waits
          SeatState.failed => seatTask(s),
          SeatState.working => 'Working',
          SeatState.shell => s.jobsLine,
          SeatState.idle => 'Idle',
          SeatState.stopped => 'Stopped',
        };
    final meta = [
      if (withoutStatusWord(statusOf(s, fleet.feedFor(host)), what) case final w?) w,
      if (s.lastActivityAt != null && !rightBar) ago(s.lastActivityAt),
      if (subagentsOn(host, s) case final subs?) subs,
      if (s.shortModel != null) s.shortModel!,
    ].join(' · ');
    return _Leaf(
      runtime: s.runtime,
      title: s.logicalId,
      mark: MainMarkOfSeat(s),
      meta: meta,
      status: statusOf(s, fleet.feedFor(host)),
      readOnly: s.sessionName == null,
      contextUsed: s.contextUsedPercent,
      said: said,
      rightBar: rightBar,
      branch: branch,
      age: s.lastActivityAt == null ? null : ago(s.lastActivityAt),
      onTap: () {
        useHost(context, host);
        detailNavigator(context).push(MaterialPageRoute(builder: (_) => seatScreen(rigName, s)));
      },
    );
  }
}
