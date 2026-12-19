import 'rig_graph_live.dart' show RigGraphLive;
import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/chat_cache.dart';
import '../../data/git_status.dart';
import '../../main.dart';
import '../../models.dart';
import '../../ssh/ssh_exec.dart';
import '../artifact_viewer.dart';
import '../chat/media_view.dart';
import '../common.dart';
import '../shells_screen.dart' show ShellsScreen;
import '../kit.dart';
import '../pr_colors.dart';
import '../link_button.dart';
import '../theme.dart';
import '../status_shape.dart';
import 'seats_tab.dart';
import 'work_queue_screen.dart';

/// Helpers the rig screen's numbers come from.
abstract final class OverviewTab {
  /// The tile counts over [seats]: running, need you, working, idle, on a shell or monitor.
  static (int, int, int, int, int) tally(List<Seat> seats) {
    var running = 0, needs = 0, working = 0, idle = 0, shell = 0;
    for (final s in seats) {
      final st = s.state;
      if (st != SeatState.stopped && st != SeatState.failed) running++;
      switch (st) {
        case SeatState.needsYou:
          needs++;
        case SeatState.working:
          working++;
        case SeatState.idle:
          idle++;
        case SeatState.shell:
          shell++;
        case SeatState.stopped || SeatState.failed:
          break;
      }
    }
    return (running, needs, working, idle, shell);
  }

  /// "15m", "1h", "1h 30m".
  /// "Snapshot 3m ago · auto every 15m".
  static String snapshotLine(Rig rig) => [
        rig.latestSnapshot != null ? 'Snapshot ${rig.latestSnapshot}' : 'No snapshot',
        if (rig.autoSnapshotEvery != null) 'auto every ${OverviewTab.every(rig.autoSnapshotEvery!)}',
      ].join(' · ');

  static String every(Duration d) =>
      d.inMinutes < 60 ? '${d.inMinutes}m' : '${d.inHours}h${d.inMinutes % 60 == 0 ? '' : ' ${d.inMinutes % 60}m'}';
}

/// Which of the rig screen's tabs a [RigBody] draws.
enum RigPart {
  /// A stopped rig's Restore panel, then the agents as a list.
  seats,

  /// The agents as a graph: their links, and each one's model, mode, context and last update.
  graph,

  /// The open work queue.
  work,

}

/// One tab of the rig screen as a scroll: Agents ([RigPart.seats], with Work, Activity and Usage beside or under them),
/// the Graph, Work or Code.
/// A stopped rig opens on its Restore panel. Every count is over agents only. Progress is its own tab.
class RigBody extends StatelessWidget {
  const RigBody({
    super.key,
    required this.part,
    required this.rig,
    required this.seats,
    required this.queue,
    this.busy = false,
    this.topology,
    this.modes = const {},
    required this.onRefresh,
    required this.onOpenSeat,
    required this.onSeatMore,
    this.footer,
    this.wide = false,
  });

  final RigPart part;
  final Rig rig;
  final List<Seat> seats;
  final List<QueueItem> queue;
  final bool busy;
  final RigTopology? topology;

  /// Permission mode by session name (or logical id), once loaded.
  final Map<String, String?> modes;

  final Future<void> Function() onRefresh;

  /// Restore from the last snapshot; offered on top while the rig is stopped.

  /// A row's tap: its chat (Claude) or terminal.
  final void Function(Seat) onOpenSeat;

  /// A row's ⋯: the seat sheet.
  final void Function(Seat) onSeatMore;

  /// At the end of the Agents tab's scroll (the Danger zone).
  final Widget? footer;

  /// The body's pane is 1000dp or more: every tab uses the width (two panes) instead of one column.
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final agents = seats.where((s) => s.isAgent).toList();
    final stopped = rig.status == 'stopped';
    void push(Widget w) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => w));

    final agentsColumn = [
      if (stopped) ...[
        Panel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('This team is stopped', style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            // The one Restore rig button is the green bar under the page.
            Text(
                rig.latestSnapshot == null
                    ? 'Restore team starts its agents again from its latest snapshot.'
                    : 'Restore team starts its agents again from the snapshot of ${rig.latestSnapshot}.',
                style: TextStyle(fontSize: kText, color: k.muted)),
          ]),
        ),
        const SizedBox(height: 16),
      ],
      if (agents.any((s) => s.notReady)) ...[StartingCard(agents: agents), const SizedBox(height: 16)],
      SectionLabel('Agents · ${agents.length}'),
      SeatList(
        seats: seats,
        modes: modes,
        onOpen: onOpenSeat,
        onMore: onSeatMore,
        onShells: (s, job) {
          final host = AppScope.read(context).active;
          if (host == null) return onOpenSeat(s);
          push(ShellsScreen(host: host, seat: s, title: s.logicalId, rigName: rig.name, tapped: job));
        },
      ),
    ];
    Widget scroll(List<Widget> children) => RefreshIndicator(
          onRefresh: onRefresh,
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 12, 20, 28), children: children),
        );
    return switch (part) {
      // The team's agents in one card, 760 at most and at the left.
      RigPart.seats => scroll([
          Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: agentsColumn),
            ),
          ),
        ]),
      // The graph centres itself in the height the tab's body gets (less the list's 12 px above and 28 under).
      RigPart.graph => LayoutBuilder(
          builder: (context, box) => scroll([
            RigGraphLive(
                rig: rig, seats: seats, topology: topology, queue: queue, onOpen: onOpenSeat, onMore: onSeatMore, height: box.hasBoundedHeight ? box.maxHeight - 40 : null),
          ]),
        ),
      // The queue as a board, and its handoffs (the Work screen, embedded), on the phone as on the Mac.
      RigPart.work => WorkScreen(key: ValueKey('work-${rig.id}'), rig: rig, embedded: true),
    };
  }

}

/// The underlined link at the end of a section label ("Queue & handoffs").
class SectionLink extends StatelessWidget {
  const SectionLink(this.label, this.onTap, {super.key});
  final String label;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => LinkButton(label, onPressed: onTap);
}

/// A count over a label, in the state color; tapping goes where the rest is.
class CountTile extends StatelessWidget {
  const CountTile(this.label, this.value,
      {super.key, this.highlight = false, this.color, this.filled = false, this.onTap});
  final String label;
  final String value;
  final bool highlight;

  /// The state's color for the number (green while seats run or work).
  final Color? color;

  /// A light wash of [color] behind the tile.
  final bool filled;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final fg = highlight ? k.wait : k.ink;
    final number = highlight ? k.wait : (color ?? k.ink);
    return Expanded(
      child: Semantics(
        button: onTap != null,
        label: '$value $label',
        onTap: onTap,
        excludeSemantics: true,
        child: Material(
          color: highlight ? k.waitFill : (filled && color != null ? color!.withValues(alpha: 0.1) : k.ground),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(kRadius),
            side: BorderSide(
                color: highlight ? k.waitLine : (filled && color != null ? color!.withValues(alpha: 0.5) : k.border)),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(kRadius),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                FittedBox(
                    child: Text(value, style: TextStyle(fontSize: kTitle, fontWeight: FontWeight.w700, color: number))),
                FittedBox(
                    child: Text(label,
                        maxLines: 1, style: TextStyle(fontSize: 11, color: filled && color != null ? color : fg))),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// A PR as a status shape: failing checks failed, open ok, merged or closed stopped.
Status prStatus(PullRequest pr) => pr.checks == 'failing'
    ? Status.failed
    : pr.state == 'OPEN'
        ? Status.ok
        : Status.stopped;

/// "● PR #42": the small PR pill in the chat's git bar.
class PrChip extends StatelessWidget {
  const PrChip(this.pr, {super.key, this.onTap});
  final PullRequest pr;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return Semantics(
      button: onTap != null,
      label: 'Pull request ${pr.number}, ${prLine(pr)}',
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(kRadius),
        child: Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(border: Border.all(color: k.border), borderRadius: BorderRadius.circular(kRadius)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            DecoratedBox(decoration: BoxDecoration(color: prColor(k, prKind(pr)), shape: BoxShape.circle), child: const SizedBox(width: 8, height: 8)),
            const SizedBox(width: 6),
            Text('PR #${pr.number}', style: TextStyle(fontSize: kSmall)),
          ]),
        ),
      ),
    );
  }
}

/// What this rig's chats made (files, images, videos) that is saved on the phone, newest first.
/// Only what was cached: a chat never opened or synced adds nothing. Hidden when there is none.
class RigMediaSection extends StatefulWidget {
  const RigMediaSection({super.key, required this.rigId});
  final String rigId;

  @override
  State<RigMediaSection> createState() => _RigMediaSectionState();
}

class _RigMediaSectionState extends State<RigMediaSection> {
  Stream<List<RigMedia>>? _media;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final cache = chatCache;
      if (!mounted || cache == null) return;
      final host = AppScope.read(context).active;
      if (host != null) {
        _host = host;
        setState(() => _media = cache.watchRigMedia(host.id, widget.rigId));
      }
    });
  }

  Host? _host;

  /// Images and videos are indexed from names in chat text, so some never existed: one batched check hides those
  /// confirmed missing. Everything shows until then, and a failed check leaves everything shown.
  final _checked = <String>{}, _gone = <String>{};
  bool _checking = false;
  DateTime? _failedAt;

  Future<void> _verify(List<RigMedia> all) async {
    final host = _host;
    final todo = [
      for (final m in all)
        if ((m.kind == 'image' || m.kind == 'video') && !_checked.contains(m.ref)) m.ref
    ];
    if (_checking || host == null || todo.isEmpty) return;
    if (_failedAt case final t? when DateTime.now().difference(t) < const Duration(seconds: 30)) return;
    _checking = true;
    SshExec? ssh;
    try {
      ssh = await SshExec.connect(host);
      final ok = await ssh.readable(todo);
      _checked.addAll(todo);
      if (mounted) setState(() => _gone.addAll(todo.where((r) => !ok.contains(r))));
    } catch (_) {
      _failedAt = DateTime.now(); // stays shown; a build after the pause tries again
    } finally {
      ssh?.close();
      _checking = false;
    }
  }

  static const _shown = 5;
  bool _all = false;

  void _open(RigMedia m) {
    switch (m.kind) {
      case 'image' || 'video':
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => MediaViewer(paths: [m.ref])));
      default:
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ArtifactViewer(path: m.ref)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final stream = _media;
    if (stream == null) return const SizedBox.shrink();
    final k = Tokens.of(context);
    return StreamBuilder<List<RigMedia>>(
      stream: stream,
      builder: (context, snap) {
        final all = snap.data ?? const <RigMedia>[];
        if (all.isNotEmpty) scheduleMicrotask(() => _verify(all));
        final media = [
          for (final m in all)
            if (!_gone.contains(m.ref)) m
        ];
        if (media.isEmpty) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SizedBox(height: 16),
          SectionLabel('Made by the team · ${media.length}'),
          BorderedList(children: [
            for (final m in _all ? media : media.take(_shown))
              ListTile(
                dense: true,
                minVerticalPadding: 12,
                leading: Icon(
                    switch (m.kind) {
                      'image' => Icons.image_outlined,
                      'video' => Icons.movie_outlined,
                      _ => Icons.description_outlined,
                    },
                    size: 20),
                title: Text(m.name ?? m.ref.split('/').last, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(ago(m.touchedAt), style: TextStyle(color: k.muted, fontSize: kSmall)),
                onTap: () => _open(m),
              ),
            if (!_all && media.length > _shown)
              ListTile(
                dense: true,
                title: Text('Show more',
                    style: TextStyle(color: k.accent, fontWeight: FontWeight.w600, decoration: TextDecoration.underline)),
                onTap: () => setState(() => _all = true),
              ),
          ]),
        ]);
      },
    );
  }
}

/// A rig that is still starting: a dashed, neutral card (a starting rig does not need you, so nothing in the accent) with an
/// ink STARTING… badge, how many agents are up, and a bar that moves. Its agents below are dimmed, "not ready", and open
/// nothing until they are up.
class StartingCard extends StatefulWidget {
  const StartingCard({super.key, required this.agents});
  final List<Seat> agents;

  @override
  State<StartingCard> createState() => _StartingCardState();
}

class _StartingCardState extends State<StartingCard> with SingleTickerProviderStateMixin {
  late final _stripes = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat();

  @override
  void dispose() {
    _stripes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final agents = widget.agents;
    final up = agents.where((s) => !s.notReady).length;
    final still = MediaQuery.disableAnimationsOf(context) || !animateStatusSpinners;
    if (still && _stripes.isAnimating) _stripes.stop();
    if (!still && !_stripes.isAnimating) _stripes.repeat();
    return CustomPaint(
      foregroundPainter: DashedBorder(k.faint, radius: kRadius),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: k.headerFill, borderRadius: BorderRadius.circular(kRadius)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: k.ink, borderRadius: BorderRadius.circular(kRadius)),
              child: Text('Starting…',
                  style: metaText(context, color: k.ground).copyWith(fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text('Setting up the team · $up of ${agents.length} ${agents.length == 1 ? 'agent' : 'agents'} up · not ready yet',
                  style: TextStyle(fontSize: kText, color: k.ink)),
            ),
          ]),
          const SizedBox(height: 10),
          // The filled part is up/total; moving stripes run over it so a slow start never reads as stuck.
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: SizedBox(
              height: 4,
              child: AnimatedBuilder(
                animation: _stripes,
                builder: (context, _) => CustomPaint(
                  painter: _StripedBar(agents.isEmpty ? 0 : up / agents.length, k.ink, k.border, still ? 0 : _stripes.value),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text('Rows open a terminal once their agent is ready. Nothing to answer yet.', style: TextStyle(fontSize: kSmall, color: k.muted)),
        ]),
      ),
    );
  }
}

/// A track with [fraction] of it filled in [fill], and diagonal stripes of the track's colour sliding over the fill by [phase].
class _StripedBar extends CustomPainter {
  _StripedBar(this.fraction, this.fill, this.track, this.phase);
  final double fraction;
  final Color fill;
  final Color track;
  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = track);
    // Never an empty bar: a starting rig always shows some fill.
    final w = size.width * fraction.clamp(0.12, 1.0);
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, w, size.height));
    canvas.drawRect(Rect.fromLTWH(0, 0, w, size.height), Paint()..color = fill);
    const step = 12.0;
    final stripe = Paint()..color = track.withValues(alpha: .55);
    for (var x = -step + phase * step; x < w + size.height; x += step) {
      canvas.drawPath(
          Path()
            ..moveTo(x, size.height)
            ..lineTo(x + size.height, 0)
            ..lineTo(x + size.height + step / 2, 0)
            ..lineTo(x + step / 2, size.height)
            ..close(),
          stripe);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_StripedBar old) =>
      old.fraction != fraction || old.phase != phase || old.fill != fill || old.track != track;
}
