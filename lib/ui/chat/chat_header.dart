import 'package:flutter/material.dart';

import '../../data/git_status.dart';
import '../../data/host_store.dart' show isDesktop;
import '../../models.dart';
import '../agent_header.dart';
import '../agent_view_switch.dart';
import '../kit.dart' show FitSpans;
import '../theme.dart';
import 'git_cards.dart';

/// The chat's AgentHeader, set up once for the single chat page and the rig's paged chat: the title and mono subtitle, the Menu, the
/// branch, the Chat | Terminal switch, then under it the seat tabs ([tabs], when there are several) and the git line (a repo).
/// [onGit] opens the git sheet.
Widget chatAgentHeader(
  BuildContext context, {
  required Seat? seat,
  required String title,
  required String subtitle,
  required VoidCallback? onMenu,
  required VoidCallback onSwitch,
  required GitStatus? git,
  required void Function(GitStatus git) onGit,
  Widget? tabs,
  List<Widget> extraActions = const [],
  bool showBack = true,
  bool showBranch = true,
}) {
  final repo = git != null && git.isRepo ? git : null;
  return AgentHeader(
    seat: seat,
    title: title,
    // Whole or not at all: 'app › conveyor · feat · live', then the last part dropped, down to the team alone, then nothing.
    subtitle: FitSpans(() {
      final parts = subtitle.split(' · ');
      return [
        for (var i = parts.length; i >= 1; i--) [TextSpan(text: parts.take(i).join(' · '))],
        [TextSpan(text: parts.first.split(' › ').last)],
        [const TextSpan(text: '')], // a cut word reads as a bug: nothing, not an ellipsis
      ];
    }(), style: mono(context)),
    menuTooltip: 'Menu',
    onMenu: onMenu,
    branch: showBranch ? repo?.branch : null,
    showing: AgentView.chat,
    views: agentViews(seat),
    onSwitch: onSwitch,
    extraActions: extraActions,
    showBack: showBack,
    tabs: tabs,
    // On the Mac a team chat has the rig bar's own git line right above it for the same checkout: not said twice under the tabs.
    gitLine: repo == null || (isDesktop && tabs != null) ? null : GitBar(git: repo, showBranch: false, onTap: () => onGit(repo)),
  );
}
