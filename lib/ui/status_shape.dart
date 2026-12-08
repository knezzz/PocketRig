import 'dart:math';

import 'package:flutter/material.dart';

import 'app_icon.dart';

import '../models.dart';
import 'kit.dart' show RuntimeGlyph;
import 'theme.dart';

/// Every state a seat, agent, rig or host can be in. A mark and a word ([StatusWord]) say it: the marks differ by shape
/// too, so the state reads without colour.
enum Status {
  /// Amber dot.
  needsYou,

  /// Green ring with a centre dot.
  working,

  /// Waiting on a shell or monitor: shown as working.
  shell,

  /// Grey ring.
  idle,

  /// Grey dash.
  stopped,

  /// Red dot with a bar: failed, offline. The row says why.
  failed,

  /// A computer reached only over SSH: up, so drawn as working; its row says how.
  degraded;

  static Status of(SeatState s) => switch (s) {
        SeatState.needsYou => Status.needsYou,
        SeatState.working => Status.working,
        SeatState.shell => Status.shell,
        SeatState.idle => Status.idle,
        SeatState.stopped => Status.stopped,
      };

  String get label => switch (this) {
        Status.needsYou => 'Needs you',
        Status.working || Status.shell => 'Working',
        Status.idle => 'Idle',
        Status.stopped => 'Stopped',
        Status.failed => 'Failed',
        Status.degraded => 'Degraded',
      };

  /// The mark's colour in [k].
  Color color(Tokens k) => switch (this) {
        Status.needsYou => k.waitDot,
        Status.working || Status.degraded => k.added,
        Status.shell => k.shell,
        Status.failed => k.removed,
        Status.idle || Status.stopped => k.muted,
      };

  /// A terminal frame's edge: only the states worth noticing (needs you, working, on a shell) color it; the rest stay neutral.
  Color? edge(Tokens k) => this == Status.needsYou || this == Status.working || this == Status.shell ? color(k) : null;

  /// A terminal's background: [Tokens.termBg] faintly washed with the [edge] color, when there is one.
  Color termBg(Tokens k) => switch (edge(k)) {
        final c? => Color.alphaBlend(c.withValues(alpha: 0.08), k.termBg),
        null => k.termBg,
      };

  /// The color for text and counts.
  Color textColor(Tokens k) => this == Status.needsYou ? k.wait : color(k);
}

/// The status mark.
class StatusShape extends StatelessWidget {
  const StatusShape(this.status, {super.key, this.size = 10, this.semantics = true});
  final Status status;
  final double size;

  /// Reads the state out; off where the row already says it in words.
  final bool semantics;

  @override
  Widget build(BuildContext context) {
    final shape = SizedBox.square(dimension: max(size, 10), child: CustomPaint(painter: _ShapePainter(status, Tokens.of(context))));
    return semantics ? Semantics(label: status.label, child: shape) : ExcludeSemantics(child: shape);
  }
}

/// The state's word in its colour.
class StatusWord extends StatelessWidget {
  const StatusWord(this.status, {super.key, this.size});
  final Status status;
  final double? size;

  @override
  Widget build(BuildContext context) => Text(status.label,
      maxLines: 1,
      style: TextStyle(
          fontSize: size ?? kSmall,
          color: status.textColor(Tokens.of(context)),
          fontWeight: status == Status.needsYou ? FontWeight.w600 : FontWeight.w400));
}

class _ShapePainter extends CustomPainter {
  _ShapePainter(this.status, this.k);
  final Status status;
  final Tokens k;

  @override
  void paint(Canvas canvas, Size size) {
    final c = status.color(k);
    final d = size.width;
    final center = size.center(Offset.zero);
    final fill = Paint()..color = c;
    final line = max(1.5, d * 0.16);
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = line
      ..color = c;
    switch (status) {
      case Status.needsYou:
        canvas.drawCircle(center, d / 2, fill);
      case Status.working || Status.shell || Status.degraded:
        // A whole circle, not an arc: an arc's seam read as a "C".
        canvas.drawCircle(center, (d - line) / 2, ring);
        canvas.drawCircle(center, d * 0.18, fill);
      case Status.idle:
        canvas.drawCircle(center, (d - line) / 2, ring);
      case Status.stopped:
        canvas.drawRect(Rect.fromCenter(center: center, width: d * 0.9, height: line), fill);
      case Status.failed:
        canvas.drawCircle(center, d / 2, fill);
        canvas.drawRect(Rect.fromCenter(center: center, width: d * 0.55, height: 2), Paint()..color = k.ground);
    }
  }

  @override
  bool shouldRepaint(_ShapePainter old) => old.status != status || old.k != k;
}

/// What a row's icon says it is; the state dot says how it is.
enum StatusKind { agent, subagent, shell }

/// A rig's or loose agent's icon (a hub vs a single robot), neutral, with its
/// status circle as a badge at the top right (bottom right would read as one run with a row's tally), so the row colors once.
class StatusIcon extends StatelessWidget {
  const StatusIcon.rig(this.status, {super.key, this.ground})
      : icon = AppIconKind.rig,
        runtime = null,
        compact = false,
        kind = StatusKind.agent;
  const StatusIcon.agent(this.status, {super.key, this.ground, this.compact = false, this.runtime})
      : icon = AppIconKind.agent,
        kind = StatusKind.agent;

  /// A subagent: a fork in blue, with the same state dot as an agent.
  const StatusIcon.subagent(this.status, {super.key, this.ground})
      : icon = AppIconKind.subagent,
        runtime = null,
        compact = true,
        kind = StatusKind.subagent;

  /// A shell: a terminal glyph in violet, with the same state dot as an agent.
  const StatusIcon.shell(this.status, {super.key, this.ground})
      : icon = AppIconKind.shell,
        runtime = null,
        compact = true,
        kind = StatusKind.shell;
  final AppIconKind icon;
  final Status status;

  /// An agent's runtime ('claude-code', 'codex', ...): its logo is the icon, in the state's colour. One with no logo gets
  /// the generic agent icon.
  final String? runtime;
  final StatusKind kind;

  /// The sidebar's size: an 18dp robot in a lighter grey with an 8dp state dot on a ring in the row's colour, no
  /// border line and no rig badge (the tree already nests rig agents), so a 28dp row keeps its height.
  final bool compact;

  /// The row's background, for the gap ring behind the badge; the card surface by default.
  final Color? ground;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final d = compact ? 18.0 : 28.0, badge = compact ? 11.0 : 16.0;
    final off = compact ? -3.0 : -5.0;
    return SizedBox.square(
      dimension: d,
      child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
        if (kind == StatusKind.agent && icon == AppIconKind.agent)
          Semantics(
            label: '${runtime == null ? 'Agent' : RuntimeGlyph.label(runtime)}, ${status.label}',
            child: ExcludeSemantics(child: StatusShape(status, size: compact ? 10 : 12)),
          )
        else
          AppIcon(icon,
              size: kind == StatusKind.agent || icon == AppIconKind.rig ? (compact ? 18 : 22) : 17,
              color: switch (kind) {
                // A subagent takes the state colour of what it is doing; idle and stopped stay grey.
                StatusKind.subagent => status == Status.idle || status == Status.stopped ? k.muted : status.color(k),
                StatusKind.shell => k.terminal,
                StatusKind.agent => k.muted,
              }),
        // A shell has no state dot: its blue icon is enough (the agent that waits on it carries the ring); an agent's state
        // is its icon's colour.
        if (kind == StatusKind.subagent || icon == AppIconKind.rig)
        Positioned(
          right: off,
          top: off,
          child: Container(
            width: badge,
            height: badge,
            alignment: Alignment.center,
            // The thin ring keeps the faint states (stopped's dashes, idle's grey) readable over the glyph's edge.
            decoration: BoxDecoration(
                color: ground ?? k.surface, shape: BoxShape.circle, border: compact ? null : Border.all(color: k.border)),
            child: StatusShape(status, size: compact ? 8 : 12),
          ),
        ),
      ]),
    );
  }
}

/// A shape with a count next to it ("● 2"), the per-state tally on project and rig rows.
class StatusCount extends StatelessWidget {
  const StatusCount(this.status, this.count, {super.key});
  final Status status;
  final int count;
  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final c = status.textColor(k);
    return Semantics(
      label: '$count ${status.label}',
      excludeSemantics: true,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        StatusShape(status, size: 8, semantics: false),
        const SizedBox(width: 5),
        Text('$count',
            style: TextStyle(
                fontFamily: fontMono,
                fontSize: kSmall,
                fontWeight: status == Status.needsYou ? FontWeight.w700 : FontWeight.w500,
                color: c)),
      ]),
    );
  }
}

/// The tally row: one [StatusCount] per non-zero state, in needs → working → shell → idle → stopped order.
class StatusTally extends StatelessWidget {
  const StatusTally(this.counts, {super.key, this.spacing = 10});
  final Map<Status, int> counts;
  final double spacing;
  @override
  Widget build(BuildContext context) {
    const order = [Status.needsYou, Status.working, Status.shell, Status.idle, Status.stopped, Status.failed];
    final shown = [
      for (final s in order)
        if ((counts[s] ?? 0) > 0) StatusCount(s, counts[s]!)
    ];
    return Wrap(spacing: spacing, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: shown);
  }
}
