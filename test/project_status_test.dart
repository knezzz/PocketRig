import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/project/project_status.dart';

QueueItem q(String id, String state, {String? to = 'impl@t', String? on, String? updated, String summary = 'Task'}) => QueueItem.fromJson({
      'qitemId': id,
      'state': state,
      'summary': summary,
      'destinationSession': to,
      if (on != null) 'blockedOn': on,
      if (updated != null) 'tsUpdated': updated,
    });

void main() {
  final now = DateTime(2026, 12, 20, 15);
  final today = DateTime(2026, 12, 20, 9).toUtc().toIso8601String();
  final old = DateTime(2026, 12, 18, 9).toUtc().toIso8601String();

  test('groups follow the Work board columns', () {
    expect(groupOf(q('a', 'pending', to: 'human@host'), now, {'a'}), StatusGroup.waiting);
    expect(groupOf(q('b', 'pending', to: 'human@host'), now, {}), StatusGroup.blocked, reason: 'an ask to someone else waits');
    expect(groupOf(q('c', 'in-progress'), now, {}), StatusGroup.progress);
    expect(groupOf(q('d', 'blocked'), now, {}), StatusGroup.blocked);
    expect(groupOf(q('e', 'done', updated: today), now, {}), StatusGroup.done);
    expect(groupOf(q('f', 'done', updated: old), now, {}), isNull);
    expect(groupOf(q('g', 'done', updated: DateTime(2026, 12, 19, 23).toUtc().toIso8601String()), now, {}), StatusGroup.done, reason: 'the Work board\'s 24 hours');
  });

  test('blocked words come from what the row waits on, none invented', () {
    final other = q('x', 'pending', summary: 'Build the API');
    expect(blockedWords(q('d', 'blocked'), {}), 'Blocked');
    expect(blockedWords(q('d', 'blocked', on: 'fold:r'), {}), 'Waiting on review');
    expect(blockedWords(q('d', 'blocked', on: 'x'), {'x': other}), 'Waiting on Build the API');
  });
}
