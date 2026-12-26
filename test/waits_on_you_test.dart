import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/models.dart';

import 'golden/fixtures.dart';

/// One source: the feed's [HostFeed.waits] is what every '!', count, graph wire and board row reads. Only an open ask to the person
/// waits on them; an FYI update and a missed scheduled call never do.
void main() {
  test('an ask appears, a missed call and an update come: only the ask waits; answered, nothing does', () async {
    await installFakes();
    final feed = fleet.feedFor(homelab);
    feed.attention = const [];
    final base = feed.needsYou, baseAsks = feed.waits.askIds.length;

    feed.attention = [
      AttentionItem(id: 'queue:q-ask', kind: 'action', summary: 'Pick a key', asker: 'lead@conveyor', answerVerb: 'answer'),
      AttentionItem(id: 'queue:qitem-watchdog-missed-1', kind: 'action', summary: "A scheduled reminder for lead didn't reach it", asker: 'lead@conveyor', answerVerb: 'answer'),
      AttentionItem(id: 'queue-update:q-fyi', kind: 'update', summary: 'Build finished', asker: 'lead@conveyor'),
    ];
    expect(feed.needsYou, base + 1, reason: 'the count and the badge: the ask only');
    expect(feed.waits.askIds.length, baseAsks + 1);
    expect(feed.waits.askIds, contains('q-ask'));
    expect(feed.waits.askIds, isNot(contains('qitem-watchdog-missed-1')));
    expect(feed.updateItems.map((i) => i.action!.id), ['queue:qitem-watchdog-missed-1', 'queue-update:q-fyi'],
        reason: 'the update and the missed call are listed in the neutral Updates section, not counted');

    feed.attention = const [];
    expect(feed.needsYou, base, reason: 'answered: the count, the ids and the graph all drop together');
    expect(feed.waits.askIds.length, baseAsks);
    expect(feed.updateItems, isEmpty);
  });
}
