import 'package:flutter/material.dart';

import 'questions_tab.dart' show activeFeedOf, statusOf;
import '../api/openrig_client.dart';
import '../data/fleet.dart';
import '../main.dart';
import '../models.dart';
import 'common.dart';
import 'kit.dart';
import 'permission_card.dart';
import 'status_shape.dart';
import 'theme.dart';

/// Brings a stopped [rig] on [host] back from its last snapshot (what
/// `rig up <name>` does). True when it's running again; says what happened.
Future<bool> restoreRig(BuildContext context, Host host, Rig rig) async {
  final messenger = ScaffoldMessenger.of(context);
  final k = Tokens.of(context);
  try {
    final r = await AppScope.clientFor(host).up(rig.name);
    if (!r.ok) throw OpenRigException(r.errors.isEmpty ? 'Restore ${r.status}' : r.errors.first);
    toastOn(messenger, k, 'Restored ${rig.name}');
    await fleet.feedFor(host).refresh();
    return true;
  } catch (e) {
    toastOn(messenger, k, 'Couldn\'t restore ${rig.name}: ${e is OpenRigException ? e.message : e}');
    return false;
  }
}

/// Asks before stopping [rig], listing what each of its agents in [seats] is
/// doing right now so nothing is cut off by surprise. Returns null when
/// cancelled, otherwise whether to take a snapshot first (on by default).
Future<bool?> confirmStopRig(BuildContext context, Rig rig, {List<Seat> seats = const [], bool restart = false}) async {
  var snapshot = true;
  final agents = seats.where((s) => s.isAgent).toList()..sort((a, b) => _urgency(a.state).compareTo(_urgency(b.state)));
  final count = agents.isNotEmpty ? agents.length : rig.nodeCount;
  final go = await confirmSheet(context,
      title: restart ? 'Restart ${rig.name}?' : 'Stop ${rig.name}?',
      body: restart
          ? 'All $count agent${count == 1 ? '' : 's'} shut down, then start again from a snapshot taken now. Work in the queue stays.'
          : 'All $count agent${count == 1 ? '' : 's'} shut down. Their sessions end; work in the queue stays.',
      action: restart ? 'Restart team' : 'Stop team',
      extra: (ctx, setSheet) {
        final k = Tokens.of(ctx);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (agents.isNotEmpty) ...[
            const SizedBox(height: 12),
            Panel(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final s in agents)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(children: [
                      StatusShape(statusOf(s, activeFeedOf(context)), size: 10, semantics: false),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text.rich(
                          TextSpan(children: [
                            TextSpan(text: s.logicalId, style: const TextStyle(fontWeight: FontWeight.w600)),
                            TextSpan(
                                text: ' ${stopNote(s)}',
                                style: TextStyle(
                                    color: s.state == SeatState.needsYou
                                        ? k.wait
                                        : s.state == SeatState.shell
                                            ? Status.shell.color(k)
                                            : k.muted)),
                          ]),
                          style: TextStyle(fontSize: kText),
                        ),
                      ),
                    ]),
                  ),
              ]),
            ),
          ],
          if (!restart) ...[
          const SizedBox(height: 4),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: snapshot,
            onChanged: (v) => setSheet(() => snapshot = v ?? true),
            title: const Text('Take a snapshot first'),
            subtitle: const Text('So Restore brings it back as it is now'),
          ),
          ],
        ]);
      });
  return go ? snapshot : null; // a restart always snapshots (snapshot stays true)
}

int _urgency(SeatState s) => switch (s) {
      SeatState.needsYou => 0,
      SeatState.working => 1,
      SeatState.shell => 2,
      SeatState.idle => 3,
      SeatState.stopped || SeatState.failed => 4,
    };

/// "is waiting for you", "asked a question", "is mid-turn", "has 1 shell running", "is idle".
String stopNote(Seat s) => switch (s.state) {
      SeatState.needsYou => PermissionAsk.from(s).isPermission ? 'is waiting for you' : 'asked a question',
      SeatState.working => 'is mid-turn',
      SeatState.shell => s.jobs.isEmpty
          ? 'is waiting on subagents'
          : 'has ${s.jobs.length} ${s.jobs.length == 1 ? 'shell' : 'shells'} running',
      SeatState.idle => 'is idle',
      SeatState.stopped => 'is already stopped',
      SeatState.failed => 'didn\'t start',
    };

/// Two separate confirmations before [rig] is deleted. True only after both.
Future<bool> confirmDeleteRig(BuildContext context, Rig rig) async {
  final running = rig.status == 'stopped' ? '' : 'All ${rig.nodeCount} agents will be shut down. ';
  if (!await confirmSheet(context,
      title: 'Delete ${rig.name}?',
      body: '${running}OpenRig forgets this team, so it can\'t be restored. Project files and team files stay.',
      action: 'Continue')) {
    return false;
  }
  if (!context.mounted) return false;
  return confirmSheet(context,
      title: 'Delete ${rig.name} for good?', body: 'This can\'t be undone.', action: 'Delete team');
}
