import 'package:flutter/material.dart';

import '../data/needs_you.dart' show needsYouAlerts;
import '../models.dart' show Seat;
import 'theme.dart';

/// Which of an agent's two screens is showing.
enum AgentView { terminal, chat }

/// Which of an agent's two views it has, and why one is missing: one rule for every screen that shows the switch.
class AgentViews {
  const AgentViews({this.terminalWhy, this.chatWhy});

  /// Why the view is unavailable (the switch's tooltip), or null when it is there.
  final String? terminalWhy, chatWhy;

  String? whyNot(AgentView v) => v == AgentView.terminal ? terminalWhy : chatWhy;
}

/// The views [seat] has: the terminal needs its tmux session; the chat needs that and Claude Code, whose session log it reads.
AgentViews agentViews(Seat? seat) {
  const noSession = 'No tmux session';
  final session = seat?.sessionName != null;
  return AgentViews(
    terminalWhy: session ? null : noSession,
    chatWhy: seat == null || !seat.isClaude ? 'Chat needs Claude Code\'s session log' : (session ? null : noSession),
  );
}

/// Chat | Terminal, the segmented switch in an agent screen's header (desktop and phone share it): the view on screen is the filled
/// segment, the other one goes to it. In a narrow header ([compact]) the segments are icons alone (the name stays in the semantics). [onChanged] gets the view to go to;
/// the screen does the going there. The other view, when it is not there ([views]), is dimmed with its reason as a tooltip and goes
/// nowhere; never hidden.
class AgentViewSwitch extends StatelessWidget {
  const AgentViewSwitch({super.key, required this.showing, required this.onChanged, this.views = const AgentViews(), this.compact = false});
  final AgentView showing;
  final bool compact;

  final AgentViews views;
  final ValueChanged<AgentView> onChanged;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    Widget segment(AgentView v) {
      final on = v == showing;
      final name = v == AgentView.chat ? 'Chat' : 'Terminal';
      final why = on ? null : views.whyNot(v);
      final go = on || why != null ? null : () => onChanged(v);
      final text = TextStyle(fontFamily: fontText, fontSize: kSmall, fontWeight: on ? FontWeight.w600 : FontWeight.w500, color: why != null ? k.faint : (on ? k.ink : k.muted));
      Widget seg = Semantics(
        button: !on,
        selected: on,
        enabled: !on && why == null,
        label: on ? name : (why == null ? 'Switch to ${name.toLowerCase()}' : 'Switch to ${name.toLowerCase()}, unavailable: $why'),
        onTap: go,
        excludeSemantics: true,
        // The segment is its own card (filled when on): the ripple runs over exactly it.
        child: Container(
          constraints: const BoxConstraints(minHeight: 32, minWidth: 32),
          decoration: BoxDecoration(
              color: on ? k.control : null, border: on ? Border.all(color: k.border) : null, borderRadius: BorderRadius.circular(9)),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: go,
              borderRadius: BorderRadius.circular(9),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 14, vertical: 6),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: compact
                      ? Icon(v == AgentView.chat ? Icons.chat_bubble_outline : Icons.terminal, size: 16, color: text.color)
                      : Text(name, style: text),
                ),
              ),
            ),
          ),
        ),
      );
      if (why != null) seg = MouseRegion(cursor: SystemMouseCursors.forbidden, child: Tooltip(message: why, triggerMode: TooltipTriggerMode.tap, child: seg));
      return seg;
    }

    // The pill behind the segments is a plain fill (not a card the ripples must match): each segment is its own card.
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: ColoredBox(
        color: k.fill,
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Row(mainAxisSize: MainAxisSize.min, children: [segment(AgentView.chat), segment(AgentView.terminal)]),
        ),
      ),
    );
  }
}

/// The route for going between an agent's terminal and chat: a short cross-fade, like a tab change, not a page slide
/// (none when the system asks for no animation).
Route<T> agentViewRoute<T>(BuildContext context, WidgetBuilder builder) {
  final still = MediaQuery.disableAnimationsOf(context);
  return PageRouteBuilder<T>(
    transitionDuration: still ? Duration.zero : kMotion,
    reverseTransitionDuration: still ? Duration.zero : kMotionOut,
    pageBuilder: (context, _, __) => builder(context),
    transitionsBuilder: (_, animation, __, child) => FadeTransition(opacity: CurvedAnimation(parent: animation, curve: kEaseOut, reverseCurve: kEaseOut.flipped), child: child),
  );
}

/// Goes to an agent's other view (chat to terminal or back) in this screen's place: the route is replaced, not stacked, so
/// switching views adds no page and Back from either leaves the agent for where it came from. [session] is the seat's
/// session: the screen it replaces lets go of the alerts focus as it goes, so the new one takes it again.
void switchAgentView(BuildContext context, WidgetBuilder builder, {String? session}) {
  final route = ModalRoute.of(context);
  final next = agentViewRoute<void>(context, builder);
  final nav = Navigator.of(context);
  if (route == null) {
    nav.push(next);
    return;
  }
  nav.replace(oldRoute: route, newRoute: next);
  // shortcut: a short delay after the old screen's dispose; a callback on its removal would be exact.
  Future<void>.delayed(const Duration(milliseconds: 400), () {
    if (next.isActive) needsYouAlerts.focusedSession = session;
  });
}
