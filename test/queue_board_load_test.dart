import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/ui/rig/queue_board.dart';

import 'golden/fixtures.dart';

void main() {
  test('the board reads every open row and today\'s changes: an old open row behind 600 newer ones still lands in its column', () async {
    final now = DateTime.utc(2026, 12, 14, 12);
    String at(Duration ago) => now.subtract(ago).toIso8601String();
    // The oldest row is still open; 600 newer rows closed, 25 of them in the last 24 hours.
    final rows = <Map<String, Object?>>[
      {'qitemId': 'old', 'state': 'pending', 'summary': 'Old open task', 'destinationSession': 'impl@conveyor', 'tsCreated': at(const Duration(days: 30)), 'tsUpdated': at(const Duration(days: 30))},
      for (var i = 0; i < 600; i++)
        {'qitemId': 'c$i', 'state': 'done', 'summary': 'Closed $i', 'destinationSession': 'impl@conveyor', 'tsCreated': at(Duration(hours: 600 - i)), 'tsUpdated': at(Duration(hours: 599 - i))},
    ];
    final reads = <Map<String, String>>[];
    // As the daemon's /api/queue/list: newest created first, activeOnly = open states, updatedSince, limit (default 100, -1 = all).
    final client = OpenRigClient(homelab,
        httpClient: MockClient((req) async {
          final q = req.url.queryParameters;
          reads.add(q);
          var out = [...rows]..sort((a, b) => '${b['tsCreated']}'.compareTo('${a['tsCreated']}'));
          if (q['activeOnly'] == '1') out = out.where((r) => const {'pending', 'in-progress', 'blocked'}.contains(r['state'])).toList();
          if (q['updatedSince'] case final since?) out = out.where((r) => '${r['tsUpdated']}'.compareTo(since) >= 0).toList();
          final limit = int.parse(q['limit'] ?? '100');
          if (limit >= 0 && out.length > limit) out = out.sublist(0, limit);
          return http.Response(jsonEncode(out), 200);
        }),
        eventSource: ({rigId, replay, lastEventId}) => const Stream.empty());

    // What the old read (the newest 500, any state) would have missed.
    expect((await client.queueHistory('conveyor', limit: 500)).any((q) => q.id == 'old'), isFalse);

    reads.clear();
    final items = await client.queueBoard('conveyor', now: now);
    expect(reads, hasLength(2));
    expect(reads.every((q) => q['limit'] == '-1' && q['rig'] == 'conveyor'), isTrue, reason: 'no cap that can cut open rows');
    final old = items.singleWhere((q) => q.id == 'old');
    expect(boardColumn(old, now), BoardColumn.todo);
    final today = items.where((q) => boardColumn(q, now) == BoardColumn.done).length;
    expect(today, 25, reason: 'the rows closed in the last 24 hours, not the 600');
    expect(items.length, 26, reason: 'each row once');
  });
}
