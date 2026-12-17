import 'package:flutter/material.dart';

import '../../models.dart';

import 'rig_host.dart' show RigHost, RigHostState, RigMode;
import '../theme.dart';

/// The rig page's actions: New (filled), Message all, Room, Reminders. A null callback greys that one out.
class RigActionSet {
  const RigActionSet({this.onNew, this.onMessageAll, this.onRoom, this.onReminders});
  final VoidCallback? onNew;
  final VoidCallback? onMessageAll;
  final VoidCallback? onRoom;
  final VoidCallback? onReminders;
}

/// The Mac's header button, 36dp tall: [+ New]. Message all, Room and Reminders are in the ⋯ menu.
///
/// [iconOnly]: a narrow bar (under [rigBarIconOnlyBelow]) shows the icons alone, with the words in a tooltip, so the rig's title
/// keeps its room.
List<Widget> rigHeaderButtons(BuildContext context, RigActionSet actions, {bool iconOnly = false}) {
  final k = Tokens.of(context);
  Widget button(String label, Widget icon, VoidCallback? on, {bool filled = false}) {
    final style = (filled ? FilledButton.styleFrom : OutlinedButton.styleFrom)(
      padding: EdgeInsets.symmetric(horizontal: iconOnly ? 0 : 12),
      textStyle: TextStyle(fontFamily: fontMono, fontSize: kText, fontWeight: FontWeight.w600),
    ).merge(compactAction);
    final child = Row(mainAxisSize: MainAxisSize.min, children: [
      IconTheme.merge(data: const IconThemeData(size: 16), child: icon),
      if (!iconOnly) ...[const SizedBox(width: 6), Text(label)],
    ]);
    final b = filled
        ? FilledButton(onPressed: on, style: style, child: child)
        : OutlinedButton(onPressed: on, style: style.copyWith(side: WidgetStatePropertyAll(BorderSide(color: k.border))), child: child);
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: iconOnly ? Tooltip(message: label, child: Semantics(label: label, child: b)) : b,
    );
  }

  return [
    button('New', const Icon(Icons.add), actions.onNew, filled: true),
  ];
}

/// 'Rig details' in a rig view's header on the Mac, a toggle: the rig's page (Agents, Messages, Progress, Code) when it is not
/// on show, the tiles when it is ([selected]). In the rig's host that is a switch inside one screen (the tiles stay alive); from
/// an agent's chat, which is no host, it replaces the chat with the rig's host on the page (Back leaves the rig).
/// Why a stopped team's Details button does nothing: it has no tiles to go back to.
const stoppedWhy = 'Restore the team to see its terminals';

class RigDetailsButton extends StatelessWidget {
  const RigDetailsButton({super.key, required this.rig, required this.projectName, this.selected = false, this.iconOnly = false, this.label = 'Team details', this.unavailable});
  final Rig rig;

  /// The button's word: 'Details' on the team's own bar, 'Team details' over an agent's chat.
  final String label;

  /// Why pressing it does nothing (a stopped team has no tiles to go back to): greys it and says so.
  final String? unavailable;
  final String projectName;
  final bool selected, iconOnly;

  @override
  Widget build(BuildContext context) => _RigViewButton(
      label: label,
      icon: Icons.info_outline,
      selected: selected,
      iconOnly: iconOnly,
      unavailable: unavailable,
      onPressed: () {
        final host = RigHost.maybeOf(context);
        if (host != null) return host.toggle();
        // A chat over this rig's live host (the enlarged tile's Chat): back to that host, on the page, not a second host (a
        // second set of connections).
        final live = RigHostState.liveFor(rig.id);
        if (live != null) {
          live.showPage();
          final route = live.route;
          Navigator.of(context).popUntil((r) => r == route || r.isFirst);
          return;
        }
        Navigator.of(context).pushReplacement(
            MaterialPageRoute<void>(builder: (_) => RigHost(rig: rig, projectName: projectName, initial: RigMode.rig)));
      });
}

class _RigViewButton extends StatelessWidget {
  const _RigViewButton({required this.label, required this.icon, required this.onPressed, this.selected = false, this.iconOnly = false, this.unavailable});
  final String label;
  final String? unavailable;
  final IconData icon;
  final VoidCallback onPressed;
  final bool selected, iconOnly;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final style = OutlinedButton.styleFrom(
      padding: EdgeInsets.symmetric(horizontal: iconOnly ? 0 : 12),
      textStyle: TextStyle(fontFamily: fontMono, fontSize: kText, fontWeight: FontWeight.w600),
      backgroundColor: selected ? k.accent.withValues(alpha: .14) : null,
      foregroundColor: selected ? k.accent : null,
    ).merge(compactAction);
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Semantics(
        selected: selected,
        enabled: unavailable == null,
        label: unavailable != null ? '$label, unavailable: $unavailable' : (iconOnly ? label : null),
        child: _maybeTip(unavailable ?? (iconOnly ? label : null), OutlinedButton(
          onPressed: unavailable == null ? onPressed : null,
          style: style.copyWith(side: WidgetStatePropertyAll(BorderSide(color: selected ? k.accent : k.border, width: selected ? 1.5 : 1))),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 16),
            if (!iconOnly) ...[const SizedBox(width: 6), Text(label)],
          ]),
        )),
      ),
    );
  }
}

Widget _maybeTip(String? message, Widget child) => message == null ? child : Tooltip(message: message, child: child);

/// Under this width a rig view's bar shows New and Rig details as icons alone, so the title is not squeezed to nothing.
const rigBarIconOnlyBelow = 520.0;
