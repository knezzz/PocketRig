import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/rig/rig_chat.dart' show canDismiss;

void main() {
  QueueItem q({String intent = 'update', String state = 'pending', String to = 'human@host'}) =>
      QueueItem(id: 'q', summary: 's', state: state, destinationSession: to, humanIntent: intent);

  test('only an open update addressed to a person can be dismissed', () {
    expect(canDismiss(q()), isTrue);
    expect(canDismiss(q(state: 'blocked')), isTrue);
    expect(canDismiss(q(state: 'done')), isFalse);
    expect(canDismiss(q(intent: 'decision')), isFalse);
    expect(canDismiss(q(to: 'lead@conveyor')), isFalse);
  });
}
