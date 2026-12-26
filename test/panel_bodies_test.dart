import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/chat_cache.dart';
import 'package:pocket_rig/ui/agent_panels.dart';

void main() {
  test('one rule for what the Images card lists', () {
    expect(isPanelMedia(RigMedia('image', 'a.png', null, DateTime(2026), 'k')), isTrue);
    expect(isPanelMedia(RigMedia('video', 'a.mp4', null, DateTime(2026), 'k')), isTrue);
    expect(isPanelMedia(RigMedia('file', 'a.dart', null, DateTime(2026), 'k')), isFalse);
  });
}
