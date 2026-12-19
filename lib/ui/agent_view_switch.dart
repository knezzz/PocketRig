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

/// The button in an agent screen's header that goes to the agent's other view: "Switch to chat" on the terminal, "Switch to
/// terminal" on the chat (desktop and phone share it). In a narrow header ([compact]) it is an icon and the view's name, still
/// read out in full, so the agent's name keeps its room. [onChanged] gets the view to go to; the screen does the going there.
class AgentViewSwitch extends StatelessWidget {
  const AgentViewSwitch({super.key, required this.showing, required this.onChanged, this.views = const AgentViews(), this.compact = false, this.iconOnly = false});
  final AgentView showing;
  final bool compact;

  /// With [compact]: only the icon (the header has to share its row with the main agent's chip).
  final bool iconOnly;

  /// The other view, when it is not there: the button is dimmed with its reason as a tooltip, and doesn't go anywhere. Never hidden.
  final AgentViews views;
  final ValueChanged<AgentView> onChanged;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final to = showing == AgentView.terminal ? AgentView.chat : AgentView.terminal;
    final label = 'Switch to ${to == AgentView.chat ? 'chat' : 'terminal'}';
    final why = views.whyNot(to);
    final go = why != null ? null : () => onChanged(to);
    final button = Semantics(
      button: true,
      enabled: why == null,
      label: why == null ? label : '$label, unavailable: $why',
      onTap: go,
      excludeSemantics: true,
      child: OutlinedButton(
        onPressed: go,
        style: OutlinedButton.styleFrom(
          padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 12),
          textStyle: TextStyle(fontFamily: fontText, fontSize: kSmall, fontWeight: FontWeight.w600),
          foregroundColor: k.ink,
          side: BorderSide(color: k.border),
        ).merge(compactAction),
        child: compact
            ? Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(to == AgentView.chat ? Icons.chat_bubble_outline : Icons.terminal, size: 16),
                if (!iconOnly) ...[const SizedBox(width: 6), Text(to == AgentView.chat ? 'Chat' : 'Terminal')],
              ])
            : Text(label),
      ),
    );
    return why == null
        ? button
        : MouseRegion(cursor: SystemMouseCursors.forbidden, child: Tooltip(message: why, triggerMode: TooltipTriggerMode.tap, child: button));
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
