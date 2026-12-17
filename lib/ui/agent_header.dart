import 'main_agent.dart';
import 'package:flutter/material.dart';

import '../data/fleet.dart' show fleet;
import '../data/host_store.dart' show isDesktop;
import '../main.dart' show AppScope;
import '../models.dart';
import 'agent_view_switch.dart';
import 'progress_bar.dart';
import 'questions_tab.dart' show asksSpoken, seatStatusOf;
import 'status_shape.dart';
import 'kit.dart' show pageHasBack;
import 'theme.dart';
import 'usage_strip.dart' show contextColor, contextWeight;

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
    final pct = s?.contextUsedPercent;
    final t = Theme.of(context).textTheme;
    // No status bar above (a desktop window): the header keeps off the window's top edge by 8dp more.
    // Under another header (no Back of its own: the rig's bar), it sits right against it.
    final topGap = showBack && MediaQuery.paddingOf(context).top == 0 ? 8.0 : 0.0;
    // The runtime's logo, as on every agent row; the state's mark follows the name.
    final mark = s == null ? null : StatusIcon.agent(runtime: s.runtime);
    // A seat at its usage limit says so under the meta line, in muted red (OpenRig 0.7.22+).
    final limit = s == null ? null : usageLimitLine(s);
    final sub = limit == null
        ? subtitle
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [subtitle, Text(limit, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kSmall, color: limitColor(k)))]);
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
    final heading = Text(title, style: t.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis);
    final name = s == null || !s.isAgent
        ? heading
        : Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(child: heading),
            if (isDesktop) MainMarkOfSeat(s),
            const SizedBox(width: 8),
            // Needs you while the agent has an ask open to you, even when its session is idle.
            if (context.getInheritedWidgetOfExactType<AppScope>()?.notifier?.active case final host?)
              ListenableBuilder(
                  listenable: fleet.feedFor(host),
                  builder: (context, _) => StatusShape(seatStatusOf(s, fleet.feedFor(host)),
                      size: 14, label: asksSpoken(s, fleet.feedFor(host))))
            else
              StatusShape(Status.of(s.state), size: 14),
          ]);
    final hasBack = showBack && pageHasBack(context);
    return Material(
      color: k.ground,
      child: Stack(children: [
        Container(
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: k.border))),
        padding: EdgeInsets.fromLTRB(0, (showBack ? 4 : 0) + topGap, 0, showBack && gitLine == null ? 8 : 4),
        child: SafeArea(
          top: showBack,
          bottom: false,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: LayoutBuilder(builder: (context, box) {
              final wide = box.maxWidth >= 640;
              return Row(children: [
                if (hasBack)
                  IconButton(
                    tooltip: 'Back',
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.chevron_left, size: 26),
                  ),
                if (mark != null) ...[mark, const SizedBox(width: 8)],
                Expanded(
                  child: Semantics(
                    header: true,
                    child: wide
                        ? Row(children: [
                            Flexible(flex: 0, child: name),
                            const SizedBox(width: 12),
                            Expanded(child: sub),
                            if (chip != null) ...[const SizedBox(width: 8), Flexible(flex: 0, child: chip)],
                          ])
                        : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                            name,
                            sub,
                          ]),
                  ),
                ),
                const SizedBox(width: 8),
                // The Mac: the context % right before the Info icon (and a 2 px line along the header's bottom edge, below).
                if (isDesktop && s != null && pct != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text('${pct.round()}%', style: mono(context, size: kSmall, color: contextColor(pct, k)).copyWith(fontWeight: contextWeight(pct))),
                  ),
                // The phone: the main agent, one tap to its Chat, in every header.
                if (!isDesktop) const MainAgentChip(compact: true),
                // The extra actions (the panels toggle) sit left of the switch, so the switch is at one x on every agent screen.
                ...extraActions,
                if (showing != null && onSwitch != null)
                  Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: AgentViewSwitch(showing: showing!, views: views, compact: !wide, iconOnly: !wide && !isDesktop && mainAgentOf(context) != null, onChanged: (_) => onSwitch!())),
                if (onShrink != null) IconButton(tooltip: 'Shrink', onPressed: onShrink, icon: const Icon(Icons.close_fullscreen, size: 18)),
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: IconButton(tooltip: menuTooltip, onPressed: onMenu, icon: const Icon(Icons.more_horiz, size: 24)),
                ),
              ]);
            })),
            if (bottom != null)
              Padding(
                // Its edges are the chat cards' edges: the header's own 20 and 8 more.
                padding: const EdgeInsets.fromLTRB(28, 4, 28, 0),
                child: bottom,
              ),
            // A phone's tabs and their rule run edge to edge; the Mac's keep the cards' edges.
            if (tabs != null) Padding(padding: EdgeInsets.fromLTRB(isDesktop ? 28 : 0, 4, isDesktop ? 28 : 0, 0), child: tabs),
            if (gitLine != null || (s != null && !isDesktop && pct != null))
              Padding(
                // The Mac's line starts where the first tab's mark does; with no tabs, under the agent's logo (8 inside its slot).
                padding: EdgeInsets.fromLTRB(isDesktop ? (tabs == null ? 28 : 40) : 20, gitLine == null ? 8 : 0, isDesktop ? 40 : 20, 0),
                child: Row(children: [
                  // The logo sits after Back: the same button, unseen and flat, keeps the line under it.
                  if (isDesktop && tabs == null && hasBack)
                    const SizedBox(
                        height: 0,
                        child: Visibility(
                            visible: false,
                            maintainSize: true,
                            maintainAnimation: true,
                            maintainState: true,
                            child: IconButton(onPressed: null, icon: Icon(Icons.chevron_left, size: 26)))),
                  if (gitLine != null) Expanded(child: gitLine!),
                  if (s != null && !isDesktop && pct != null) ...[
                    if (gitLine != null) ...[const SizedBox(width: 8), SizedBox(width: 32, child: ContextBar(pct, height: 4))]
                    else Expanded(child: ContextBar(pct, height: 4)),
                    const SizedBox(width: 8),
                    Text('${pct.round()}%', style: mono(context, size: kSmall, color: contextColor(pct, k))),
                  ],
                ]),
              ),
          ]),
        ),
      ),
        // The Mac: the context as a 2 px line along the bottom edge (over its 1 px border), from the left, no track.
        if (isDesktop && s != null && pct != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 2,
            child: Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(widthFactor: (pct / 100).clamp(0.0, 1.0), child: ColoredBox(color: contextColor(pct, k), child: const SizedBox.expand())),
            ),
          ),
      ]),
    );
  }
}
