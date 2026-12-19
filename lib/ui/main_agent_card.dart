import 'package:flutter/material.dart';

import '../models.dart';
import 'kit.dart' show RuntimeGlyph;
import 'questions_tab.dart' show seatStatusOf;
import 'status_shape.dart';
import 'theme.dart';
import '../data/fleet.dart' show HostFeed;

/// The phone Home's quick card for an active team: "lead · main of Design team" and what it is doing, in the state's colour.
/// A tap opens the agent. One per active team that has a main agent.
class MainAgentCard extends StatelessWidget {
  const MainAgentCard({super.key, required this.seat, required this.team, required this.feed, required this.onTap});
  final Seat seat;
  final String team;
  final HostFeed feed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final status = seatStatusOf(seat, feed);
    final ink = status == Status.idle || status == Status.stopped ? k.muted : status.color(k);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        button: true,
        label: 'Main agent of $team: ${seat.logicalId}, ${status.label}',
        excludeSemantics: true,
        onTap: onTap,
        child: Material(
          color: k.surface,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(kRadius), side: BorderSide(color: status == Status.needsYou ? k.waitLine : k.border)),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(kRadius),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 64),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(children: [
                  RuntimeGlyph(seat.runtime, size: 20, color: ink),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text.rich(
                        TextSpan(children: [
                          TextSpan(text: seat.logicalId, style: TextStyle(fontWeight: FontWeight.w600, color: ink)),
                          TextSpan(text: ' · main of $team', style: TextStyle(color: k.muted)),
                        ]),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: kText),
                      ),
                      Text(status.label, style: metaText(context, color: ink)),
                    ]),
                  ),
                  Icon(Icons.chevron_right, size: 20, color: k.muted),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
