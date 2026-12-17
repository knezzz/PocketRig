import 'package:flutter/material.dart';

import '../../models.dart';
import '../action_rows.dart';
import '../app_icon.dart';
import '../new_session_sheet.dart' show startAgentInFolder;
import '../rig_screen.dart' show RigScreen;
import '../../main.dart' show AppScope;
import '../kit.dart' show PageHeader;
import '../project_tally.dart' show rigIconColor;
import '../theme.dart';
import 'rig_actions.dart';
import 'rig_header.dart';
import 'rig_host.dart' show RigMode;
import 'rig_subline.dart' show RigSubLine;
import 'rig_room.dart' show RigRoomScreen, RemindersScreen, broadcastToRig;

/// The rig's own actions, the same on every rig view (its page, its tiles, an agent's chat): + New, Message all, Room, Reminders.
RigActionSet rigActionSet(BuildContext context, Rig rig, List<Seat> seats) {
  final cwd = RigWithSeats(rig, seats).primaryCwd;
  return RigActionSet(
    onNew: cwd == null ? null : () => startAgentInFolder(context, cwd),
    onMessageAll: rig.status == 'stopped' ? null : () => broadcastToRig(context, rig),
    onRoom: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RigRoomScreen(rig: rig))),
    onReminders: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RemindersScreen(rig: rig, seats: seats))),
  );
}

/// The rig's ⋯ sheet on a phone: + New, Message all, Room, Reminders and Rig details above the rig's options. The rig page's
/// ⋯ and an agent's 'Rig actions…' show it. [onRigPage]: it is the rig page, so no Rig details.
void showRigSheet(BuildContext context, Rig rig, List<Seat> seats,
    {required String projectName, bool onRigPage = false, VoidCallback? onDeleted}) {
  final set = rigActionSet(context, rig, seats);
  final rows = rigActionRows(context, rig, seats, projectName: projectName, onDeleted: onDeleted);
  final own = <ActionRow>[
    (Icons.add, 'New', null, set.onNew),
    (Icons.campaign_outlined, 'Message all', null, set.onMessageAll),
    (Icons.forum_outlined, 'Room', null, set.onRoom),
    (Icons.notifications_none, 'Reminders', null, set.onReminders),
    if (!onRigPage)
      (
        Icons.info_outline,
        'Team details',
        null,
        () => Navigator.of(context).pushReplacement(
            MaterialPageRoute<void>(builder: (_) => RigScreen(rig: rig, projectName: projectName)))
      ),
  ];
  showActionRows(context, rig.name, (items: [...own, ...rows.items], danger: rows.danger));
}

/// The rig's fixed row of actions, for a view's header: on a window wide enough [+ New] [Rig details] and the ⋯, whose menu has
/// Message all, Room and Reminders above the rig's options; narrower (a phone) only the ⋯, whose sheet has those same actions above the
/// options. [onRigPage]: this is the rig page (no Team details in its sheet). [view]: the team's own screen, showing that view, so
/// the bar is [+ New] [Details] [⋯]; null over an agent's chat, which keeps Rig details. [onDeleted] lets the view leave when
/// the rig goes.
List<Widget> rigBarActions(
  BuildContext context, {
  required Rig rig,
  required List<Seat> seats,
  required String projectName,
  required bool wide,
  bool onRigPage = false,
  RigMode? view,
  bool iconOnly = false,
  VoidCallback? onDeleted,
}) {
  final set = rigActionSet(context, rig, seats);
  void more() {
    if (wide) {
      // New and Rig details are on the bar; Message all, Room and Reminders are the first rows here.
      final rows = rigActionRows(context, rig, seats, projectName: projectName, onDeleted: onDeleted);
      showActionRows(context, rig.name, (
        items: [
          (Icons.campaign_outlined, 'Message all', null, set.onMessageAll),
          (Icons.forum_outlined, 'Room', null, set.onRoom),
          (Icons.notifications_none, 'Reminders', null, set.onReminders),
          ...rows.items,
        ],
        danger: rows.danger,
      ));
    } else {
      showRigSheet(context, rig, seats, projectName: projectName, onRigPage: onRigPage, onDeleted: onDeleted);
    }
  }

  return [
    if (wide && view != null) ...[
      // The team's own screen: New, then one Details button, selected while the page shows, a way to the tiles from there, and from the
      // tiles a way to the page. Message all, Room and Reminders are in the ⋯ menu.
      ...rigHeaderButtons(context, set, iconOnly: iconOnly),
      RigDetailsButton(
          rig: rig,
          projectName: projectName,
          label: 'Details',
          selected: view == RigMode.rig,
          iconOnly: iconOnly,
          unavailable: view == RigMode.rig && rig.status == 'stopped' ? stoppedWhy : null),
    ] else if (wide) ...[
      // Over an agent's chat: New, Rig details and the ⋯.
      ...rigHeaderButtons(context, set, iconOnly: iconOnly),
      RigDetailsButton(rig: rig, projectName: projectName, selected: onRigPage, iconOnly: iconOnly),
    ],
    IconButton(tooltip: 'Team options', icon: const Icon(Icons.more_horiz), onPressed: more),
  ];
}

/// The rig's title, the same in every view (v3): its name, and ' · host' when there is more than one host.
String rigTitle(BuildContext context, Rig rig) {
  final store = AppScope.of(context);
  final host = store.active;
  final host1 = store.hosts.length > 1 && host != null ? ' · ${host.name}' : '';
  return '${host?.rigLabel(rig.name) ?? rig.name}$host1';
}

/// The rig's header above an agent's chat on the Mac: the page's own header (the same PageHeader, so the same height, the same x
/// and y for every button, the ⋯ at the right edge), without a Back (the agent's header under it has it).
class RigBar extends StatelessWidget {
  const RigBar({super.key, required this.rig, required this.seats, required this.projectName, this.showBack = false, this.view, this.onDeleted});
  final Rig rig;

  /// The tiles (the team's own screen): the bar has New and the Details button. Null over an agent's chat.
  final RigMode? view;
  final List<Seat> seats;
  final String projectName;

  /// The tiles screen has no agent header under it: the Back is this one's.
  final bool showBack;

  /// The rig was deleted from its ⋯: leave the view. Default: pop it.
  final VoidCallback? onDeleted;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final host = AppScope.of(context).active;
    return LayoutBuilder(
      builder: (context, box) => PageHeader(
        titleIcon: AppIcon(AppIconKind.rig, size: 22, color: rigIconColor(k, RigWithSeats(rig, seats), host)),
        title: rigTitle(context, rig),
        showBack: showBack,
        dense: true,
        // The same line as the rig page's, right under the title.
        subtitle: RigSubLine(rig: rig, seats: seats, projectName: projectName, tight: true),
        actions: rigBarActions(context,
            rig: rig,
            seats: seats,
            projectName: projectName,
            wide: true,
            view: view,
            iconOnly: box.maxWidth < rigBarIconOnlyBelow,
            onDeleted: onDeleted ?? () => Navigator.of(context).maybePop()),
      ),
    );
  }
}
