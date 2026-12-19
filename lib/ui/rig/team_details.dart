import 'package:flutter/material.dart';

import '../../main.dart' show AppScope;
import '../../models.dart';
import '../setting_row.dart';
import '../theme.dart';
import 'rig_actions.dart' show deleteRig, stopRig;
import 'rig_messages_section.dart';

/// A team's Details tab: where it runs (computer, project, folder, worktree, how long), what it holds, and Stop (Delete once it has
/// stopped). Rows are the app's one [SettingRow].
class TeamDetails extends StatelessWidget {
  const TeamDetails({super.key, required this.rig, required this.seats, required this.projectName, required this.onDeleted, this.active = true});
  final Rig rig;
  final String projectName;
  final List<Seat> seats;
  final VoidCallback onDeleted;

  /// The tab is on show: the Messages read the transcripts only then.
  final bool active;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final host = AppScope.of(context).active;
    final cwd = RigWithSeats(rig, seats).primaryCwd;
    final agents = seats.where((s) => s.isAgent).toList();
    final claude = agents.where((s) => s.isClaude).length;
    final codex = agents.length - claude;
    final stopped = rig.status == 'stopped';
    final redButton = OutlinedButton(
        style: OutlinedButton.styleFrom(foregroundColor: k.removed),
        onPressed: () => stopped ? deleteRig(context, rig, onDeleted: onDeleted) : stopRig(context, rig, seats),
        child: Text(stopped ? 'Delete…' : 'Stop…'));
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      children: [
        Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SettingGroup('About', [
              if (host != null) SettingRow('Computer', value: host.name),
              if (host != null && host.rigLabel(rig.name) != rig.name) SettingRow('Name in OpenRig', sub: 'The team is shown under another name in this app.', value: rig.name),
              SettingRow('Project', value: projectName),
              if (cwd != null) SettingRow('Folder', value: cwd, monoValue: true),
              if (cwd != null) SettingRow('Worktree', value: worktreeName(cwd) ?? 'main checkout'),
              if (rig.uptime != null) SettingRow('Up for', value: rig.uptime),
            ]),
            SettingGroup('Seats', [
              SettingRow('Agents',
                  sub: [if (claude > 0) '$claude Claude Code', if (codex > 0) '$codex Codex'].join(', '), value: '${agents.length}'),
            ]),
            SettingGroup('Team', [
              SettingRow(stopped ? 'Delete team' : 'Stop team',
                  sub: stopped ? 'Removes it from the computer.' : 'Agents stop. The chats stay.', trailing: redButton),
            ]),
            const SizedBox(height: 20),
            RigMessagesSection(rig: rig, active: active),
            ]),
          ),
        ),
      ],
    );
  }
}
