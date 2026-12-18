// Goldens for a pull request's state in GitHub's own colours (open, draft, merged, closed), light and dark: the git card, the state
// pill, the one line and the chip.
//
//   flutter test test/golden/pr_states_golden_test.dart --update-goldens   # regenerate
import 'package:alchemist/alchemist.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/git_status.dart';
import 'package:pocket_rig/data/host_store.dart';
import 'package:pocket_rig/ui/chat/git_cards.dart' show PrCard;
import 'package:pocket_rig/ui/kit.dart';
import 'package:pocket_rig/ui/pr_colors.dart';
import 'package:pocket_rig/ui/rig/overview_tab.dart' show PrChip;
import 'package:pocket_rig/ui/theme.dart';

import 'fixtures.dart';

late HostStore _store;

final _prs = [
  PullRequest(number: 41, title: 'Reply everywhere', state: 'OPEN', checksPassed: 3, checksPending: 1),
  PullRequest(number: 42, title: 'Draft: graph panel', state: 'OPEN', isDraft: true, checksPassed: 2),
  PullRequest(number: 43, title: 'Questions tab', state: 'MERGED', checksPassed: 4),
  PullRequest(number: 44, title: 'Old idea', state: 'CLOSED', checksFailed: 1),
];

Widget _panel() => Scaffold(
      body: Builder(builder: (context) {
        final k = Tokens.of(context);
        return ListView(padding: const EdgeInsets.all(12), children: [
          for (final pr in _prs) ...[
            PrCard(pr: pr),
            const SizedBox(height: 4),
            Row(children: [
              PrChip(pr),
              const SizedBox(width: 8),
              Pill(prWord(prKind(pr)), fill: prFill(k, prKind(pr))),
              const SizedBox(width: 8),
              Expanded(child: Text.rich(prLineSpan(k, pr), style: TextStyle(fontSize: kSmall, color: k.muted), maxLines: 1, overflow: TextOverflow.ellipsis)),
            ]),
            const SizedBox(height: 16),
          ],
        ]);
      }),
    );

void main() {
  setUp(() async => _store = await installFakes());
  goldenTest(
    'Pull request states in GitHub colours',
    fileName: '2f_pr_states',
    builder: () => GoldenTestGroup(columns: 2, children: [
      GoldenTestScenario(name: 'light', child: phone(_store, _panel(), height: 900, width: 360)),
      GoldenTestScenario(name: 'dark', child: phone(_store, _panel(), dark: true, height: 900, width: 360)),
    ]),
  );
}
