import '../questions_tab.dart' show activeFeedOf, statusOf;
import '../main_agent.dart' show MainMarkOfSeat;
import 'package:flutter/material.dart';

import '../../data/agent_jobs.dart' show AgentJob, capShells;
import '../../data/fleet.dart' show fleet;
import '../../api/openrig_client.dart' show OpenRigException;
import '../../main.dart' show AppScope;
import '../../models.dart';
import '../common.dart';
import '../kit.dart';
import '../permission_card.dart';
import '../status_shape.dart';
import '../theme.dart';
import '../subagent_open.dart' show canOpenSubagent, requestSubagent;

/// The rig's agents: what the counts, the list and the
/// stop sheet all count. Terminal seats are listed apart and never counted.
List<Seat> agentsOf(List<Seat> seats) => seats.where((s) => s.isAgent).toList();

/// The List view: one card, a row per agent. Tapping a
/// row opens it ([onOpen]: chat or terminal); its ⋯ opens the seat sheet
/// ([onMore]). Terminal seats follow under their own strip.
class SeatList extends StatelessWidget {
  const SeatList({
    super.key,
    required this.seats,
    required this.onOpen,
    required this.onMore,
    this.modes = const {},
    this.onShells,
  });
  final List<Seat> seats;
  final void Function(Seat) onOpen;
  final void Function(Seat) onMore;

  /// A shell row (or '+N more', with a null job) opens the agent's shells list; without it the agent opens.
  final void Function(Seat, AgentJob?)? onShells;

  /// Permission mode by session name (or logical id), once loaded.
  final Map<String, String?> modes;

  /// Rebuilt as the host's feed changes: its subagents come and go.
  @override
  Widget build(BuildContext context) {
    // Without a host scope (a bare list) there are no subagents to show.
    final host = context.dependOnInheritedWidgetOfExactType<AppScope>()?.notifier?.active;
    return host == null ? _list(context, null) : ListenableBuilder(listenable: fleet.feedFor(host), builder: (context, _) => _list(context, host));
  }

  /// The subagents and shells [seat] is running, one step in under it: the same row, their own icons. A subagent opens its
  /// log (its agent when it has none yet); a shell opens its agent.
  List<Widget> _nested(BuildContext context, Host? host, Seat seat) => [
        if (host != null)
          for (final sub in fleet.feedFor(host).subagentsOf(seat))
            AgentRow(
              name: sub.title,
              status: Status.working,
              kind: StatusKind.subagent,
              task: sub.type,
              age: ago(sub.lastWrite ?? sub.started),
              indent: 28,
              moreSlot: true,
              onTap: canOpenSubagent(sub) ? () => requestSubagent(host, seat, sub) : () => onOpen(seat),
              openLabel: '${sub.title}, subagent of ${seat.logicalId}, running',
            ),
        // At most three, then '+N more'; each opens the agent's shells list.
        ...() {
          final (:shown, :more) = capShells(seat.jobs);
          void open(AgentJob? j) => onShells != null ? onShells!(seat, j) : onOpen(seat);
          return [
            for (final j in shown)
              AgentRow(
                name: j.short,
                status: Status.shell,
                kind: StatusKind.shell,
                task: j.isMonitor ? 'monitor' : 'shell',
                age: 'up ${ago(appNow().subtract(j.elapsed))}',
                indent: 28,
                moreSlot: true,
                onTap: () => open(j),
                openLabel: '${j.short}, ${j.isMonitor ? 'monitor' : 'shell'} of ${seat.logicalId}, running',
              ),
            if (more > 0)
              AgentRow(
                name: '+$more more',
                status: Status.shell,
                kind: StatusKind.shell,
                indent: 28,
                moreSlot: true,
                noIcon: true,
                onTap: () => open(null),
                openLabel: '$more more shells of ${seat.logicalId}',
              ),
          ];
        }(),
      ];

  Widget _list(BuildContext context, Host? host) {
    final k = Tokens.of(context);
    final agents = agentsOf(seats);
    final terminals = seats.where((s) => !s.isAgent).toList();
    if (agents.isEmpty && terminals.isEmpty) {
      return Panel(
        child: Text('No agents yet.', style: TextStyle(fontSize: kText, color: k.muted)),
      );
    }
    Widget strip(String label, {bool first = false}) => Container(
          height: 30,
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration:
              BoxDecoration(color: k.headerFill, border: first ? null : Border(top: BorderSide(color: k.divider))),
          child: Text(label, style: sectionLabelStyle(context)),
        );
    final children = <Widget>[];
    for (final s in agents) {
      children.add(SeatRow(seat: s, mode: modes[s.sessionName ?? s.logicalId], onTap: () => onOpen(s), onMore: () => onMore(s)));
      children.addAll(_nested(context, host, s));
    }
    if (terminals.isNotEmpty) {
      children.add(strip('terminals', first: children.isEmpty));
      for (final s in terminals) {
        children.add(SeatRow(seat: s, onTap: () => onOpen(s), onMore: () => onMore(s)));
      }
    }
    return Material(
      color: k.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius), side: BorderSide(color: k.border)),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
  }
}

/// A seat in the List view, as the one [AgentRow]: its icon with the state dot, its name (NEEDS YOU in the accent), what it
/// is doing or asking, its age and context; a ⋯ for the seat sheet. [mode] is kept for callers that pass it.
class SeatRow extends StatelessWidget {
  const SeatRow({super.key, required this.seat, required this.onTap, required this.onMore, this.mode});
  final Seat seat;
  final String? mode;
  final VoidCallback onTap;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final s = seat;
    final ctx = s.contextUsedPercent;
    // A seat still starting: dimmed, no context, nothing to open yet.
    final starting = s.notReady;
    // A seat that did not launch: red, with the daemon's reason, and Retry.
    final failed = s.launchFailed;
    final status = starting && !failed ? Status.stopped : statusOf(s, activeFeedOf(context));
    return AgentRow(
      name: s.logicalId,
      mainMark: s.isMain ? MainMarkOfSeat(s) : null,
      status: status,
      kind: s.isAgent ? StatusKind.agent : StatusKind.shell,
      runtime: s.runtime,
      needsYou: status == Status.needsYou && !starting && !failed,
      stateInName: s.isAgent && !starting,
      // An agent's second line is its model (the runtime's word when none); one that did not start, is not ready or is at its limit says so instead.
      task: !s.isAgent ? (s.state == SeatState.stopped ? 'Stopped' : 'shell') : seatRowLine(s),
      askHint: s.isAgent && status == Status.needsYou && !starting && !failed ? askLine(s) : null,
      taskColor: failed ? k.removed : (usageLimitLine(s) == null ? (s.isAgent ? k.muted : null) : limitColor(k)),
      action: failed ? _RetryLaunch(seat: s) : null,
      tint: starting || status == Status.idle ? k.surface : status.wash(k, k.surface, color: status.color(k)),
      dim: starting,
      onTap: starting ? null : onTap,
      onMore: onMore,
      moreTooltip: '${s.logicalId} details',
      openLabel:
          '${s.logicalId}, ${seatLabel(s)}${ctx != null ? ', context ${ctx.round()} percent used' : ''}, ${s.isClaude ? 'opens the chat' : 'opens the terminal'}',
    );
  }
}

/// A failed seat's Retry: starts its launch again; the rig page's poll shows it come up.
class _RetryLaunch extends StatefulWidget {
  const _RetryLaunch({required this.seat});
  final Seat seat;

  @override
  State<_RetryLaunch> createState() => _RetryLaunchState();
}

class _RetryLaunchState extends State<_RetryLaunch> {
  bool _busy = false;

  /// The next poll brings a new Seat: until then a second tap would only make the daemon refuse a launch that is running.
  @override
  void didUpdateWidget(_RetryLaunch old) {
    super.didUpdateWidget(old);
    if (!identical(old.seat, widget.seat)) _busy = false;
  }

  Future<void> _retry() async {
    final api = AppScope.clientOf(context);
    if (api == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final k = Tokens.of(context);
    final seat = widget.seat;
    setState(() => _busy = true);
    try {
      await api.retrySeatLaunch(seat);
      toastOn(messenger, k, 'Starting ${seat.logicalId} again');
    } catch (e) {
      if (mounted) setState(() => _busy = false);
      toastOn(messenger, k, 'Couldn\'t retry ${seat.logicalId}: ${e is OpenRigException ? e.message : e}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return OutlinedButton(
      onPressed: _busy ? null : _retry,
      style: compactAction.merge(OutlinedButton.styleFrom(foregroundColor: k.removed, side: BorderSide(color: k.removed))),
      child: const Text('Retry', style: TextStyle(fontWeight: FontWeight.w600)),
    );
  }
}

/// The widest a seat's card gets in the rig's graph (on a phone and on a wide page alike).
const graphCardMax = 280.0;

/// "opus-4-5 · Accept edits · effort high": model, permission mode, effort. Context used is the row's bar.
String seatSettings(Seat seat, String? mode) => [
      seatModelLabel(seat) ?? 'default model',
      if (mode != null) PermissionMode.fromWire(mode)?.label ?? mode,
      if (seat.effort != null) 'effort ${seat.effort}',
    ].join(' · ');

/// What a seat asks, short: "Run npm test?", "Edit lib/a.dart?", "Asked you
/// to pick an option", or "waiting for approval" when the daemon doesn't say which tool.
String askLine(Seat seat) {
  final ask = PermissionAsk.from(seat);
  if (!ask.isPermission) return ask.detail;
  return switch (ask.tool) {
    null => 'waiting for approval',
    'Bash' => 'Run ${ask.detail}?',
    final t => '$t ${ask.detail}?',
  };
}

/// "Run npm test?", "asked a question", "working · 1 queued", "idle · queue empty": what a seat is doing, without its age.
String seatTask(Seat seat) {
  if (seat.launchFailed) return 'Didn\'t start${seat.latestError == null || seat.latestError!.isEmpty ? '' : ': ${seat.latestError}'}';
  if (seat.notReady) return 'not ready';
  if (usageLimitLine(seat) case final limit?) return limit;
  final queued = seat.activeWorkCount > 0 ? '${seat.activeWorkCount} queued' : null;
  return switch (seat.state) {
    SeatState.needsYou => askLine(seat),
    SeatState.failed => 'Failed', // said above, with the reason
    SeatState.working => ['Working', if (queued != null) queued].join(' · '),
    SeatState.shell => [seat.jobsLine, if (queued != null) queued].join(' · '),
    SeatState.idle => ['Idle', queued ?? 'queue empty'].join(' · '),
    SeatState.stopped => 'Stopped',
  };
}

/// An agent row's second line: the model (the runtime's word when none); a seat that did not start, is not ready or is at its usage
/// limit says so instead, as nothing else does.
String? seatRowLine(Seat s) => s.launchFailed || s.notReady || usageLimitLine(s) != null ? seatTask(s) : seatAgentLine(s);

/// [seatTask], with how long a waiting seat has waited: "Run npm test? · 2m".
String seatLine(Seat seat) =>
    seat.state == SeatState.needsYou && !seat.notReady && seat.waitingSince != null ? '${seatTask(seat)} · ${ago(seat.waitingSince)}' : seatTask(seat);
