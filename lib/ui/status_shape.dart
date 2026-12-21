import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart' show ValueListenable, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;

import 'app_icon.dart';

import '../data/host_store.dart' show isDesktop;
import '../models.dart';
import 'kit.dart' show RuntimeGlyph;
import 'theme.dart';

/// Every state a seat, agent, rig or host can be in. One mark says it ([StatusShape]), with the word as its tooltip and
/// screen-reader label: the marks differ by shape, so the state reads without colour.
enum Status {
  /// Amber warning triangle.
  needsYou,

  /// Green spinner.
  working,

  /// Waiting on a shell or monitor: shown as working.
  shell,

  /// Small grey dot.
  idle,

  /// Grey square.
  stopped,

  /// Red disc with a cross: it broke, and the row says why.
  failed,

  /// Grey circle with a slash: a computer that doesn't answer.
  unreachable,

  /// A computer reached only over SSH: up, so a green ring with a dot; its row says how.
  degraded,

  /// Fine and nothing running: an online computer, passed checks, an open PR. The same still ring; [working] spins, so it
  /// is only for what is working now.
  ok;

  static Status of(SeatState s) => switch (s) {
        SeatState.needsYou => Status.needsYou,
        SeatState.failed => Status.failed,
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
        Status.unreachable => 'Unreachable',
        Status.ok => 'OK',
        Status.degraded => 'Degraded',
      };

  /// The mark's colour in [k].
  Color color(Tokens k) => switch (this) {
        Status.needsYou || Status.degraded => k.waitDot, // degraded is a warning: the needs-you amber, in its own ring shape
        Status.working || Status.ok => k.added,
        Status.shell => k.shell, // says 'Working' like an agent that works, in its own blue: what runs is a shell
        Status.failed => k.removed,
        Status.idle || Status.stopped || Status.unreachable => k.muted,
      };

  /// A terminal frame's edge: only the states worth noticing (needs you, working, on a shell) color it; the rest stay neutral.
  Color? edge(Tokens k) => this == Status.needsYou || this == Status.working || this == Status.shell ? color(k) : null;

  /// The one wash of a status: its [edge] colour (none for the quiet states) faintly over [over] (a terminal's or a card's ground),
  /// [alpha] by default stronger on dark, where 14% of green reads as neutral. Tiles and work items both use it.
  /// A card may name a colour the table's edge lacks ([color]: red for a failed task; a failed terminal stays neutral).
  Color wash(Tokens k, Color over, {double? alpha, Color? color}) => switch (color ?? edge(k)) {
        final c? => Color.alphaBlend(c.withValues(alpha: alpha ?? (k.isDark ? 0.18 : 0.14)), over),
        null => over,
      };

  /// A terminal's background: [Tokens.termBg] with a faint [wash] (8%: its text sits on it all day).
  Color termBg(Tokens k) => wash(k, k.termBg, alpha: 0.08);
}

/// The status mark. A working agent's spins, unless the app is in the background or the system asks for no motion.
class StatusShape extends StatelessWidget {
  const StatusShape(this.status, {super.key, this.size = 10, this.semantics = true, this.label, this.color});

  /// The working spinner's colour when it is not the status's own (a running shell's blue).
  final Color? color;

  /// What it says when it means more than its status word ("Waiting for you, 25 questions"); null for [Status.label].
  final String? label;
  final Status status;
  final double size;

  /// Reads the state out and shows it on hover; off where the row already says it in words.
  final bool semantics;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final shape = SizedBox.square(
        dimension: max(size, 10),
        child: status == Status.working || status == Status.shell ? _Spinner(color ?? status.color(k)) : CustomPaint(painter: _ShapePainter(status, k)));
    if (!semantics) return ExcludeSemantics(child: shape);
    // Manual: a mouse still gets it on hover, and a finger's long press stays the row's.
    return Tooltip(
        message: label ?? status.label,
        triggerMode: TooltipTriggerMode.manual,
        excludeFromSemantics: true,
        child: Semantics(label: label ?? status.label, child: shape));
  }
}

/// The one clock every spinner turns by: a step every 1/12 s, so all the spinners on screen change in the same frame (N spinners
/// are one frame 12 times a second, not N timers each asking for their own). It runs only while a spinner is turning.
class _SpinClock {
  static const steps = 24; // one turn; 12 of them a second
  static final step = ValueNotifier<int>(0);
  static Timer? _timer;
  static int _users = 0;

  static void join() {
    if (_users++ == 0) _timer = Timer.periodic(const Duration(milliseconds: 1000 ~/ 12), (_) => step.value = (step.value + 1) % steps);
  }

  static void leave() {
    if (--_users == 0) {
      _timer?.cancel();
      _timer = null;
    }
  }
}

/// Three quarters of a ring, turning in 12 steps a second, 15 degrees each (one turn in 2 s; a 60 fps ticker kept the whole window
/// drawing at every vsync for one small icon); still with reduce motion, in the background, or where tickers are off (a hidden tab).
class _Spinner extends StatefulWidget {
  const _Spinner(this.color);
  final Color color;

  @override
  State<_Spinner> createState() => _SpinnerState();
}

class _SpinnerState extends State<_Spinner> {
  bool _on = false;
  ValueListenable<TickerModeData>? _tickers;

  void _sync() {
    final on = animateStatusSpinners && windowActive.value && !MediaQuery.disableAnimationsOf(context) && (_tickers?.value.enabled ?? true);
    if (on == _on) return;
    _on = on;
    on ? _SpinClock.join() : _SpinClock.leave();
    // A tab turning its tickers off does it while the tree builds: the rebuild waits for the frame's end.
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => mounted ? setState(() {}) : null);
    } else {
      setState(() {});
    }
  }

  @override
  void initState() {
    super.initState();
    windowActive.addListener(_sync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final t = TickerMode.getValuesNotifier(context);
    if (!identical(t, _tickers)) {
      _tickers?.removeListener(_sync);
      _tickers = t..addListener(_sync);
    }
    _sync();
  }

  @override
  void dispose() {
    windowActive.removeListener(_sync);
    _tickers?.removeListener(_sync);
    if (_on) _SpinClock.leave();
    super.dispose();
  }

  // The clock drives the painter's repaint only: no widget listens to it, so a step builds nothing and marks nothing above the
  // spinner's own layer dirty.
  @override
  Widget build(BuildContext context) =>
      RepaintBoundary(child: CustomPaint(size: Size.infinite, painter: _ArcPainter(widget.color, _on ? _SpinClock.step : null)));
}

/// The spinner's step now (for tests).
@visibleForTesting
int debugSpinStep() => _SpinClock.step.value;

class _ArcPainter extends CustomPainter {
  _ArcPainter(this.color, this.clock) : super(repaint: clock);
  final Color color;

  /// The shared step clock while the spinner turns; null: still.
  final ValueListenable<int>? clock;

  @override
  void paint(Canvas canvas, Size size) {
    final line = max(1.5, size.width * 0.16);
    final step = clock?.value ?? 0;
    if (step != 0) {
      canvas
        ..translate(size.width / 2, size.height / 2)
        ..rotate(step * 2 * pi / _SpinClock.steps)
        ..translate(-size.width / 2, -size.height / 2);
    }
    canvas.drawArc((Offset.zero & size).deflate(line / 2), -pi / 2, 1.5 * pi, false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = line
          ..strokeCap = StrokeCap.round
          ..color = color);
  }

  @override
  bool shouldRepaint(_ArcPainter old) => old.color != color || !identical(old.clock, clock);
}

/// [line] without the state's word, which the row's icon already says: 'Idle · queue empty' reads 'queue empty'.
String? withoutStatusWord(Status status, String? line) {
  if (line == null) return null;
  final word = status.label.toLowerCase(), said = line.toLowerCase();
  if (said == word) return null;
  return said.startsWith('$word · ') ? line.substring(word.length + 3) : line;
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
          color: status.color(Tokens.of(context)),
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
        // The ! is cut out of the triangle (even-odd), so it shows the row behind.
        canvas.drawPath(
            Path()
              ..fillType = PathFillType.evenOdd
              ..moveTo(d / 2, d * 0.04)
              ..lineTo(d, d * 0.94)
              ..lineTo(0, d * 0.94)
              ..close()
              ..addRect(Rect.fromLTRB(d * 0.43, d * 0.36, d * 0.57, d * 0.64))
              ..addRect(Rect.fromLTRB(d * 0.43, d * 0.72, d * 0.57, d * 0.85)),
            fill);
      case Status.degraded || Status.ok:
        canvas.drawCircle(center, (d - line) / 2, ring);
        canvas.drawCircle(center, d * 0.18, fill);
      case Status.idle:
        canvas.drawCircle(center, d * 0.22, fill);
      case Status.stopped:
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: center, width: d * 0.7, height: d * 0.7), Radius.circular(d * 0.08)), fill);
      case Status.failed:
        canvas.drawCircle(center, d / 2, fill);
        final cross = Paint()
          ..strokeWidth = line
          ..color = k.ground;
        canvas.drawLine(Offset(d * 0.32, d * 0.32), Offset(d * 0.68, d * 0.68), cross);
        canvas.drawLine(Offset(d * 0.68, d * 0.32), Offset(d * 0.32, d * 0.68), cross);
      case Status.unreachable:
        canvas.drawCircle(center, (d - line) / 2, ring);
        canvas.drawLine(Offset(d * 0.22, d * 0.78), Offset(d * 0.78, d * 0.22), ring);
      case Status.working || Status.shell:
        break; // [_Spinner] draws these.
    }
  }

  @override
  bool shouldRepaint(_ShapePainter old) => old.status != status || old.k != k;
}

/// What a row's icon says it is; the state dot says how it is.
enum StatusKind { agent, subagent, shell }

/// A rig's or loose agent's icon (a hub vs a single robot), neutral, with its
/// status circle as a badge at the top right (bottom right would read as one run with a row's tally), so the row colors once.
/// The colour of an agent's or shell's name, one rule for every list (the sidebar's rows and the Teams page's): its status colour,
/// grey while idle or stopped, a running shell blue.
Color nameInkOf(Status status, StatusKind kind, Tokens k) =>
    kind == StatusKind.shell && status == Status.working ? Status.shell.color(k) : statusInk(status, k);

/// The one rule for a status's ink: idle and stopped grey, every other status its own colour.
Color statusInk(Status status, Tokens k) => status == Status.idle || status == Status.stopped ? k.muted : status.color(k);

class StatusIcon extends StatelessWidget {
  const StatusIcon.rig(this.status, {super.key, this.ground})
      : icon = AppIconKind.rig,
        runtime = null,
        tint = null,
        word = null,
        glyph = null,
        compact = false,
        kind = StatusKind.agent;
  const StatusIcon.agent({super.key, this.ground, this.compact = false, this.runtime, this.tint, this.word, this.glyph})
      : status = null,
        icon = AppIconKind.agent,
        kind = StatusKind.agent;

  /// A subagent: a fork in its state's colour; its row shows the state at the right end, like an agent's.
  const StatusIcon.subagent(this.status, {super.key, this.ground})
      : icon = AppIconKind.subagent,
        runtime = null,
        tint = null,
        word = null,
        glyph = null,
        compact = true,
        kind = StatusKind.subagent;

  /// A shell: its process's glyph (the prompt's by default), blue while it runs and grey when idle.
  const StatusIcon.shell(this.status, {super.key, this.ground, AppIconKind glyph = AppIconKind.shell})
      : icon = glyph,
        runtime = null,
        tint = null,
        word = null,
        glyph = null,
        compact = true,
        kind = StatusKind.shell;
  final AppIconKind icon;
  /// Null for an agent: its row says the state at the right end.
  final Status? status;

  /// An agent's runtime ('claude-code', 'codex', ...): its logo is the icon, in one colour. One with no logo gets
  /// the generic agent icon.
  final String? runtime;

  /// The logo's colour in place of the muted grey: the sidebar shows an agent's state this way.
  final Color? tint;

  /// The state's word, shown as the logo's tooltip on hover (the colour is not the only signal).
  final String? word;
  final StatusKind kind;

  /// The sidebar's size: an 18dp robot in a lighter grey with an 8dp state dot on a ring in the row's colour, no
  /// border line and no rig badge (the tree already nests rig agents), so a 28dp row keeps its height.
  final bool compact;

  /// The runtime logo's size when it is not the default (the team's Agents rows: 22).
  final double? glyph;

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
          Tooltip(
            message: word ?? RuntimeGlyph.label(runtime),
            triggerMode: word == null ? TooltipTriggerMode.manual : null,
            excludeFromSemantics: true,
            child: RuntimeGlyph(runtime, size: glyph ?? (isDesktop ? 16 : (compact ? 18 : 20)), color: tint ?? k.muted),
          )
        else
          AppIcon(icon,
              size: kind == StatusKind.agent || icon == AppIconKind.rig ? (compact ? 18 : 22) : 17,
              color: switch (kind) {
                // A subagent takes the state colour of what it is doing; idle and stopped stay grey.
                StatusKind.subagent => statusInk(status!, k),
                StatusKind.shell => nameInkOf(status!, StatusKind.shell, k),
                StatusKind.agent => k.muted,
              }),
        // Only a rig has the badge: a subagent's state is at its row's right end, like an agent's; a shell has none.
        if (icon == AppIconKind.rig)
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
            child: StatusShape(status!, size: compact ? 8 : 12, semantics: false),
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
    final c = status.color(k);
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
