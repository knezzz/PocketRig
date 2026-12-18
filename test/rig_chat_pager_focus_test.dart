import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/chat/rig_chat_pager.dart' show leavesPage;

void main() {
  test("a page change that lands on the agent already on screen (the pager jumped to keep it after a page was inserted before it) leaves nothing, so the focus stays", () {
    expect(leavesPage('rig.lead', 'rig.lead'), isFalse);
  });

  test('a swipe or a tab tap to another agent leaves the page: its focus is released', () {
    expect(leavesPage('rig.lead', 'rig.impl'), isTrue);
  });
}
