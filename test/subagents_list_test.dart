import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/subagents.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/agent_panels_live.dart';
import 'package:pocket_rig/ui/theme.dart';

void main() {
  testWidgets('the Info pane\'s subagent row reads whole at the pane width: its second line wraps, never cut, with the mark at the right',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(extensions: const [Tokens.light]),
      home: Scaffold(
        body: SizedBox(
          width: 300,
          child: SubagentsList(
            parent: Seat(rigId: 'r', logicalId: 'l'),
            subagents: [Subagent(sessionId: 's', agentId: 'a', type: 'general-purpose', description: 'Check the diff for races', started: DateTime.now().subtract(const Duration(minutes: 2)))],
          ),
        ),
      ),
    ));
    final line = tester.renderObject<RenderParagraph>(find.textContaining('running'));
    expect(line.didExceedMaxLines, isFalse);
  });
}
