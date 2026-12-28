import 'main_agent.dart' show MainMarkOfSeat;
import 'package:flutter/material.dart';

import '../data/fleet.dart' show fleet;
import '../data/host_store.dart' show isDesktop;
import '../main.dart' show AppScope;
import '../models.dart';
import 'agent_view_switch.dart';
import 'questions_tab.dart' show asksSpoken, statusOf;
import 'status_shape.dart';
import 'kit.dart' show PageHeader, pageHasBack, panelRouteName;
import 'theme.dart';

/// The one header of an agent's chat and terminal, one row: back, the runtime's mark with the state's shape at its
/// corner, the name, the meta line, the branch, then Terminal | Chat, the panels toggle and ⋯. On a narrow window the meta
/// sits under the name. [bottom] is what sits under the row (the chat's git line, the terminal's connection state), in
/// the chat's column; a phone adds the context bar and % under it.
class AgentHeader extends StatelessWidget {
  const AgentHeader({
    super.key,
    required this.seat,
    required this.title,
    required this.subtitle,
    required this.menuTooltip,
    required this.onMenu,
    this.branch,
    this.showing,
    this.onSwitch,
    this.views = const AgentViews(),
    this.extraActions = const [],
    this.bottom,
    this.tabs,
    this.gitLine,
    this.showBack = true,
    this.onShrink,
  });

  /// Null for a project shell: no mark, no context.
  final Seat? seat;
  final String title;
  final Widget subtitle;
  final String menuTooltip;
  final VoidCallback? onMenu;

  /// The checkout's branch, as a chip after the meta line.
  final String? branch;

  /// The view on screen, with [onSwitch] to go to the other; null hides the switch (an agent that is not Claude).
  final AgentView? showing;
  final VoidCallback? onSwitch;
  final AgentViews views;
  final List<Widget> extraActions;
  final Widget? bottom;

  /// The team's agent tabs: edge to edge on a phone. [gitLine] sits under them, with the phone's context bar at its right.
  final Widget? tabs, gitLine;

  /// The Mac's enlarged tile: the icon that puts it back in the grid (between the switch and ⋯). Null with one agent: nothing to shrink to.
  final VoidCallback? onShrink;

  /// False under another header that has the Back (the rig's, over an enlarged tile's row).
  final bool showBack;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final s = seat;
    // The runtime's logo, as on every agent row; the state's mark follows the name.
    final mark = s == null ? null : StatusIcon.agent(runtime: s.runtime);
    // A seat at its usage limit says so under the meta line, in muted red (OpenRig 0.7.22+).
    final limit = s == null ? null : usageLimitLine(s);
    final model = s == null || !s.isAgent ? null : seatModelLabel(s, effort: true);
    final line = model == null
        ? subtitle
        : Row(children: [
            ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 140),
                child: Text(model, style: TextStyle(fontSize: kSmall, color: k.muted), maxLines: 1, overflow: TextOverflow.ellipsis)),
            const SizedBox(width: 8),
            Expanded(child: subtitle),
          ]);
    final sub = limit == null
        ? line
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [line, Text(limit, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kSmall, color: limitColor(k)))]);
    final worktree = worktreeName(s?.cwd);
    final chip = branch == null
        ? null
        : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(border: Border.all(color: k.border), borderRadius: BorderRadius.circular(kRadius)),
              child: Text(branch!, style: mono(context, size: kSmall, color: k.muted), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            // Under the branch: the worktree the seat runs in (nothing in the main checkout).
            if (worktree != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(worktree, style: mono(context, size: kSmall, color: k.faint), maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
          ]);
    // The seat's marks follow the name; the title itself is the string, wrapping to two lines on a phone.
    final trail = s == null || !s.isAgent
        ? null
        : Row(mainAxisSize: MainAxisSize.min, children: [
            MainMarkOfSeat(s),
            const SizedBox(width: 8),
            // Needs you while the agent has an ask open to you, even when its session is idle.
            if (context.getInheritedWidgetOfExactType<AppScope>()?.notifier?.active case final host?)
              ListenableBuilder(
                  listenable: fleet.feedFor(host),
                  builder: (context, _) => StatusShape(statusOf(s, fleet.feedFor(host)),
                      size: 14, label: asksSpoken(s, fleet.feedFor(host))))
            else
              StatusShape(statusOf(s, null), size: 14),
          ]);
    // A phone's tabs and their rule run edge to edge (the header's bottom bleeds); what else sits under the row pads itself to 20.
    final bleed = !isDesktop;
    // PageHeader's Back (44 wide) comes before the logo; the Mac's line starts 8 inside the logo's slot, or 12 inside the first tab.
    final hasBack = showBack && pageHasBack(context) && !(isDesktop && ModalRoute.of(context)?.settings.name == panelRouteName);
    final under = [
      if (bottom != null) Padding(padding: EdgeInsets.symmetric(horizontal: bleed ? 20 : 0), child: bottom),
      if (tabs != null) Padding(padding: const EdgeInsets.only(top: 4), child: tabs),
      if (gitLine != null)
        Padding(
          padding: EdgeInsets.fromLTRB(bleed ? 20 : (tabs == null ? (hasBack ? 44.0 : 0.0) + 8 : 12), 0, bleed ? 20 : 12, 0),
          child: gitLine,
        ),
    ];
    final t = Theme.of(context).textTheme;
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth - 40 >= 640;
      // A narrow title that does not fit beside the controls (back, logo, switch, menu, status) goes full width under them, up to two
      // lines, so it is never cut to a few letters; the header grows only then. The room beside the controls is about 250 px less than the row.
      final titlePainter = TextPainter(
          text: TextSpan(text: title, style: t.titleMedium), textDirection: TextDirection.ltr, textScaler: MediaQuery.textScalerOf(context), maxLines: 1)
        ..layout();
      final titleWidth = titlePainter.width;
      titlePainter.dispose();
      final stacked = !wide && titleWidth > box.maxWidth - 40 - 250 - 48 * extraActions.length;
      final rows = [
        if (stacked)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: bleed ? 20 : 0),
            child: Semantics(
              header: true,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Flexible(child: Text(title, style: t.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis)),
                  if (trail != null) ...[const SizedBox(width: 8), trail],
                ]),
                sub,
              ]),
            ),
          ),
        ...under,
      ];
      return PageHeader(
        title: stacked ? '' : title,
        compact: true,
        dense: !showBack,
        showBack: showBack,
        titleLines: 2,
        titleIcon: mark,
        titleTrail: stacked ? null : trail,
        // Wide: the meta line and the branch sit beside the name; narrow: the meta line under it.
        beside: wide
            ? Row(children: [
                Expanded(child: sub),
                if (chip != null) ...[const SizedBox(width: 8), Flexible(flex: 0, child: chip)],
              ])
            : null,
        subtitle: wide || stacked ? null : sub,
        // The extra actions (the panels toggle) sit left of the switch, so the switch is at one x on every agent screen.
        actions: [
          ...extraActions,
          if (showing != null && onSwitch != null)
            Padding(
                padding: const EdgeInsets.only(right: 8),
                child: AgentViewSwitch(showing: showing!, views: views, compact: !wide, onChanged: (_) => onSwitch!())),
          if (onShrink != null) IconButton(tooltip: 'Shrink', onPressed: onShrink, icon: const Icon(Icons.close_fullscreen, size: 18)),
          IconButton(tooltip: menuTooltip, onPressed: onMenu, icon: const Icon(Icons.more_horiz, size: 24)),
        ],
        bottomGap: 4,
        // The header's own bottom padding is off with something under the row; the 5 below it keep the chat body clear of the keyboard window (chat_pills).
        endsWithTabs: rows.isNotEmpty,
        bottomBleed: bleed && rows.isNotEmpty,
        bottom: rows.isEmpty
            ? null
            : Padding(padding: const EdgeInsets.only(bottom: 5), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: rows)),
      );
    });
  }
}
