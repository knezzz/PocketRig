import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/git_status.dart';
import 'package:pocket_rig/ui/kit.dart';
import 'package:pocket_rig/ui/pr_colors.dart';
import 'package:pocket_rig/ui/theme.dart';

PullRequest pr(String state, {bool draft = false}) => PullRequest(number: 1, title: 't', state: state, isDraft: draft);

void main() {
  test("a pull request's state is GitHub's: open, draft (an open PR marked draft), merged, closed", () {
    expect(prKind(pr('OPEN')), PrKind.open);
    expect(prKind(pr('OPEN', draft: true)), PrKind.draft);
    expect(prKind(pr('MERGED')), PrKind.merged);
    expect(prKind(pr('CLOSED', draft: true)), PrKind.closed, reason: 'a closed draft is closed');
    expect(prLine(pr('OPEN', draft: true)), startsWith('Draft'));
  });

  test("GitHub's Primer colours, light and dark; the four states differ", () {
    const light = Tokens.light, dark = Tokens.dark;
    expect(prColor(light, PrKind.open), const Color(0xFF1A7F37));
    expect(prColor(light, PrKind.merged), const Color(0xFF8250DF));
    expect(prColor(light, PrKind.closed), const Color(0xFFCF222E));
    expect(prColor(dark, PrKind.open), const Color(0xFF3FB950));
    expect(prColor(dark, PrKind.merged), const Color(0xFFA371F7));
    expect(prColor(dark, PrKind.closed), const Color(0xFFF85149));
    for (final k in [light, dark]) {
      expect({for (final s in PrKind.values) prColor(k, s)}, hasLength(4));
    }
  });

  test("merged is not 'done' on a pull request, and statusTone no longer knows it", () {
    expect(statusTone('merged'), Tone.light);
    expect(statusTone('done'), Tone.done);
  });

  testWidgets("the state word of a PR line is in its colour, the rest is not", (tester) async {
    late TextSpan span;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      span = prLineSpan(Tokens.of(context), pr('MERGED'));
      return const SizedBox();
    })));
    final word = span.children!.first as TextSpan;
    expect(word.text, 'Merged');
    expect(word.style!.color, isNot(equals(span.children!.last.style?.color)));
  });
}
