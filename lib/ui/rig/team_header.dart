import 'package:flutter/material.dart';

import '../../data/host_store.dart' show isDesktop;
import '../../data/fleet.dart' show fleet;
import '../../main.dart' show AppScope;
import '../../models.dart';
import '../team_grid.dart';
import '../kit.dart' show PageHeader;
import '../project_tally.dart' show SeatTally, rigStatus;
import '../status_shape.dart';
import '../theme.dart';
import 'rig_bar.dart' show showRigSheet;

/// The team's header, one on every view of a team (Agents, Graph, Tiles, Output, Work, Details): its name in its status colour
/// with the status icon after it, 'project · computer · N agents · N needs you' under it (the phone keeps project and computer),
/// and one ⋯ at the right whose list has New, Message all, Room, Reminders and the team's options. [bottom] is the tab row.
PageHeader teamHeader(BuildContext context,
    {required Rig rig, required List<Seat> seats, required String projectName, Widget? bottom, VoidCallback? onDeleted, bool showBack = true, bool withMore = true}) {
  final k = Tokens.of(context);
  final host = AppScope.of(context).active;
  final withSeats = RigWithSeats(rig, seats);
  final status = rigStatus(withSeats, host);
  final tally = SeatTally(host, [withSeats], const []);
  final agents = seats.where((s) => s.isAgent).length;
  final parts = [
    projectName,
    if (host != null) host.name,
    if (isDesktop && agents > 0) '$agents ${agents == 1 ? 'agent' : 'agents'}',
    if (isDesktop && tally.needs > 0) '${tally.needs} ${tally.needs == 1 ? 'needs' : 'need'} you',
  ];
  return PageHeader(
    title: host?.rigLabel(rig.name) ?? rig.name,
    titleIcon: TeamGrid(withSeats, size: 22, feed: host == null ? null : fleet.feedFor(host)),
    titleColor: status.color(k),
    titleTrail: StatusShape(status, size: 18),
    showBack: showBack,
    subtitle: Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(parts.join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: k.muted, fontSize: kSmall)),
    ),
    actions: [
      if (withMore)
      // A bordered 44 box: its edge, not an ink inside it, sits on the gutter (a bare IconButton is moved out by the header).
      SizedBox.square(
        dimension: 44,
        child: IconButton(
          tooltip: 'Team options',
          icon: const Icon(Icons.more_horiz),
          style: IconButton.styleFrom(
              fixedSize: const Size(44, 44),
              backgroundColor: k.control,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kCardRadius), side: BorderSide(color: k.divider))),
          onPressed: () => showRigSheet(context, rig, seats, projectName: projectName, onRigPage: true, onDeleted: onDeleted)),
      ),
    ],
    bottom: bottom,
    endsWithTabs: bottom != null,
  );
}
