import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
class RigDetailsButton extends StatelessWidget {
  const RigDetailsButton({super.key, required this.rig, required this.projectName, this.selected = false, this.iconOnly = false});
  final Rig rig;
  final String projectName;
  final bool selected, iconOnly;

  @override
  Widget build(BuildContext context) => _RigViewButton(
      label: 'Team details',
      icon: Icons.info_outline,
      selected: selected,
      iconOnly: iconOnly,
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
  const _RigViewButton({required this.label, required this.icon, required this.onPressed, this.selected = false, this.iconOnly = false});
  final String label;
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
        label: iconOnly ? label : null,
        child: _maybeTip(iconOnly ? label : null, OutlinedButton(
          onPressed: onPressed,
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

/// The team's own bar on the Mac: Details | Tiles, its two views (docs/queue-board-2026-12-13.md, part 1). The same segmented
/// control as an agent's Chat | Terminal, 28 tall, the selected segment on `control`; left and right move between the two. A
/// stopped team has no tiles: Tiles is there but disabled, and says why. [iconOnly]: a narrow bar shows a page and a grid, the
/// words as tooltips.
class RigViewSwitch extends StatelessWidget {
  const RigViewSwitch({super.key, required this.rig, required this.projectName, required this.view, this.iconOnly = false});
  final Rig rig;
  final String projectName;
  final RigMode view;
  final bool iconOnly;

  static const stoppedWhy = 'Restore the team to see its terminals';

  void _go(BuildContext context, RigMode to) {
    if (to == view) return;
    final host = RigHost.maybeOf(context);
    if (host != null) return host.show(to);
    // A page with no host of its own (opened plain): the rig's live host, or a new one, on that view.
    final live = RigHostState.liveFor(rig.id);
    if (live != null) {
      live.show(to);
      final route = live.route;
      Navigator.of(context).popUntil((r) => r == route || r.isFirst);
      return;
    }
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => RigHost(rig: rig, projectName: projectName, initial: to)));
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final stopped = rig.status == 'stopped';
    Widget segment(RigMode m, String label, IconData icon) {
      final on = view == m;
      final why = m == RigMode.tiles && stopped ? stoppedWhy : null;
      final tap = why == null ? () => _go(context, m) : null;
      final other = m == RigMode.rig ? RigMode.tiles : RigMode.rig;
      final seg = Semantics(
        button: true,
        selected: on,
        enabled: why == null,
        inMutuallyExclusiveGroup: true,
        label: why == null ? label : '$label, unavailable: $why',
        excludeSemantics: true,
        onTap: tap,
        child: CallbackShortcuts(
          bindings: {
            SingleActivator(m == RigMode.rig ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft): () {
              if (other == RigMode.tiles && stopped) return;
              _go(context, other);
            },
          },
          child: FocusableActionDetector(
            enabled: why == null,
            mouseCursor: why == null ? SystemMouseCursors.click : SystemMouseCursors.forbidden,
            actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => tap?.call())},
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: tap,
              child: AnimatedContainer(
                duration: motionOf(context, kMotionFlip),
                curve: kEaseOut,
                height: 22,
                padding: EdgeInsets.symmetric(horizontal: iconOnly ? 8 : 14),
                decoration: BoxDecoration(
                  color: on ? k.control : Colors.transparent,
                  borderRadius: BorderRadius.circular(kRadius - 1),
                  border: on ? Border.all(color: k.border) : null,
                ),
                // Hugs its label: centred up and down only, so a header's width never stretches the segment.
                child: Center(
                  widthFactor: 1,
                  child: iconOnly
                      ? Icon(icon, size: 14, color: on ? k.ink : (why == null ? k.muted : k.muted.withValues(alpha: 0.5)))
                      : Text(label,
                          style: TextStyle(
                              fontFamily: fontMono,
                              fontSize: kText,
                              fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                              color: on ? k.ink : (why == null ? k.muted : k.muted.withValues(alpha: 0.5)))),
                ),
              ),
            ),
          ),
        ),
      );
      final tip = why ?? (iconOnly ? label : null);
      return tip == null ? seg : Tooltip(message: tip, triggerMode: TooltipTriggerMode.tap, child: seg);
    }

    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Semantics(
        label: 'Team view',
        container: true,
        child: Container(
          height: 28,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(color: k.fill, borderRadius: BorderRadius.circular(kRadius)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            segment(RigMode.rig, 'Details', Icons.article_outlined),
            const SizedBox(width: 2),
            segment(RigMode.tiles, 'Tiles', Icons.grid_view),
          ]),
        ),
      ),
    );
  }
}

Widget _maybeTip(String? message, Widget child) => message == null ? child : Tooltip(message: message, child: child);

/// Under this width a rig view's bar shows New and Rig details as icons alone, so the title is not squeezed to nothing.
const rigBarIconOnlyBelow = 520.0;
