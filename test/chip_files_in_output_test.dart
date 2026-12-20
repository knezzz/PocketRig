import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/chat/media_index.dart';
import 'package:pocket_rig/chat/transcript.dart';

import 'golden/fixtures.dart';

void main() {
  test('every file the chat\'s files chip names is a file the Output page lists (the same transcript, the same index)', () {
    final lines = [
      ...chatLog,
      // A written image is Output's Images, not its Files changed; the chip does not count it.
      '{"type":"assistant","uuid":"a9","message":{"id":"m9","content":[{"type":"tool_use","id":"t9","name":"Write","input":{"file_path":"$app/docs/flow.png","content":"x"}}]}}',
    ];
    final t = ChatTranscript()..addAll(lines);
    final indexed = {for (final h in indexLogLines(lines).hits) if (h.kind == 'file') h.ref};
    final chip = [for (final e in chipFiles(t)) e.key];
    expect(chip, isNotEmpty);
    expect(t.changedFiles.keys, contains('$app/docs/flow.png'), reason: 'the png was written');
    expect(chip, isNot(contains('$app/docs/flow.png')), reason: 'and is not a changed file');
    expect(chip.toSet().difference(indexed), isEmpty);
    expect(indexed, isNot(contains('$app/docs/flow.png')));
  });
}
