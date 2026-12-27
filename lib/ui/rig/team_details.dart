import 'package:flutter/material.dart';

import '../../main.dart' show AppScope;
import '../../models.dart';
import '../../data/host_store.dart' show isDesktop;
import '../page_column.dart' show FullRow, PageGrid, pageGap, pagePadding;
import '../kit.dart' show Section;
import '../setting_row.dart';
import '../theme.dart';
import 'rig_messages_section.dart';
import 'team_activity.dart';
import 'work_queue_screen.dart' show WorkScreen;
import 'rig_actions.dart' show deleteRig, restartRig, stopRig;

/// A team's Details tab: where it runs (computer, project, folder, worktree, how long), what it holds, and Stop (Delete once it has
/// stopped). Rows are the app's one [SettingRow].
class TeamDetails extends StatefulWidget {
  const TeamDetails({super.key, required this.rig, required this.seats, required this.projectName, required this.onDeleted, this.active = true});
  final Rig rig;
  final String projectName;
  final List<Seat> seats;
  final VoidCallback onDeleted;

  /// The tab is on show: the Messages read the transcripts only then.
  final bool active;

  @override
  State<TeamDetails> createState() => _TeamDetailsState();
}

class _TeamDetailsState extends State<TeamDetails> {
  /// The team file's name, once the daemon says which file launched the team; no row without one.
  String? _file;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    AppScope.clientOf(context)?.rigSpecSource(widget.rig.id).then((p) {
      if (mounted && p != null) setState(() => _file = p.split('/').last);
    }, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    final (rig, seats, projectName, onDeleted, active) = (widget.rig, widget.seats, widget.projectName, widget.onDeleted, widget.active);
    final k = Tokens.of(context);
    final host = AppScope.of(context).active;
    final cwd = RigWithSeats(rig, seats).primaryCwd;
    final agents = seats.where((s) => s.isAgent).toList();
    final claude = agents.where((s) => s.isClaude).length;
    final codex = agents.length - claude;
    final stopped = rig.status == 'stopped';
    final redButton = OutlinedButton(
        style: OutlinedButton.styleFrom(foregroundColor: k.kill),
        onPressed: () => stopped ? deleteRig(context, rig, onDeleted: onDeleted) : stopRig(context, rig, seats),
        child: Text(stopped ? 'Delete…' : 'Stop…'));
    return ListView(
      padding: pagePadding(bottom: 24),
      children: [
        PageGrid(children: [
            FullRow(child: _TwoColumns(
              left: [
            Section('About', gap: 18, children: [
              if (host != null) SettingRow('Computer', value: host.name),
              if (host != null && host.rigLabel(rig.name) != rig.name) SettingRow('Name in OpenRig', sub: 'The team is shown under another name in this app.', value: rig.name),
              SettingRow('Project', value: projectName),
              if (cwd != null) SettingRow('Folder', value: cwd, monoValue: true),
              if (cwd != null) SettingRow('Worktree', value: worktreeName(cwd) ?? 'main checkout'),
              if (_file != null) SettingRow('Team file', value: _file, monoValue: true),
          if (rig.uptime != null) SettingRow('Started', value: '${rig.uptime} ago'),
            ]),
              ],
              right: [
            Section('Seats', gap: 18, children: [
              SettingRow('Agents',
                  sub: [if (claude > 0) '$claude Claude Code', if (codex > 0) '$codex Codex'].join(', '), value: '${agents.length}'),
            ]),
            Section('Team', gap: 18, children: [
          if (!stopped)
            SettingRow('Restart team',
                sub: 'Stops every agent, then starts them again',
                trailing: OutlinedButton(onPressed: () => restartRig(context, rig, seats), child: const Text('Restart…'))),
              SettingRow(stopped ? 'Delete team' : 'Stop team',
                  sub: stopped ? 'Removes it from the computer.' : 'Agents stop. The chats stay.', trailing: redButton),
            ]),
              ],
            )),
            FullRow(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            RigMessagesSection(rig: rig, active: active),
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => WorkScreen(rig: rig, initialTab: 1))),
              icon: const Icon(Icons.forum_outlined, size: 18),
              label: const Text('Handoffs between agents'),
              style: sheetAction,
            ),
            ])),
            FullRow(child: TeamActivity(rig: rig, seats: seats)),
        ]),
      ],
    );
  }
}

/// About on the left, Seats and Team stacked on the right, so both columns end near the same height; one column when narrow.
class _TwoColumns extends StatelessWidget {
  const _TwoColumns({required this.left, required this.right});
  final List<Widget> left, right;

  @override
  Widget build(BuildContext context) {
    Widget col(List<Widget> c) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: c);
    if (!isDesktop) return col([...left, ...right]);
    return LayoutBuilder(
        builder: (context, box) => box.maxWidth < 900
            ? col([...left, ...right])
            : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: col(left)),
                const SizedBox(width: pageGap),
                Expanded(child: col(right)),
              ]));
  }
}
