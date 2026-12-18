import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/git_status.dart';
import 'package:pocket_rig/ui/kit.dart';
import 'package:pocket_rig/ui/pr_colors.dart';
import 'package:pocket_rig/ui/status_shape.dart' show Status;
import 'package:pocket_rig/ui/theme.dart';

PullRequest pr(String state, {bool draft = false}) => PullRequest(number: 1, title: 't', state: state, isDraft: draft);

void main() {
  statusTests();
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

void statusTests() {
  test('one table: a status word has one colour in a pill, a line of text and a mark', () {
    const k = Tokens.light;
    for (final w in ['active', 'in-progress', 'running', 'open', 'working']) {
      expect(statusColorOf(k, w), Status.working.textColor(k), reason: w);
    }
    for (final w in ['done', 'completed', 'passing', 'approved', 'answered']) {
      expect(statusColorOf(k, w), Status.ok.textColor(k), reason: w);
    }
    for (final w in ['blocked', 'failed', 'denied']) {
      expect(statusColorOf(k, w), Status.failed.textColor(k), reason: w);
    }
    expect(statusColorOf(k, 'needs you'), k.wait);
    expect(statusColorOf(k, 'pending'), Status.idle.textColor(k), reason: 'pending was ink as a pill, muted as a seat; one now');
    expect(statusColorOf(k, 'canceled'), k.muted);
    expect(Status.shell.textColor(k), Status.working.textColor(k), reason: "a seat on a shell says 'Working'");
    // The pill's style follows the same word.
    expect(statusTone('degraded'), Tone.good);
    expect(statusTone('blocked'), Tone.bad);
    expect(statusTone('pending'), Tone.outline);
  });

  test("GitHub's check colours: success green, failure red, pending amber, light and dark", () {
    PullRequest pr({int pass = 0, int fail = 0, int pend = 0}) =>
        PullRequest(number: 1, title: 't', state: 'OPEN', checksPassed: pass, checksFailed: fail, checksPending: pend);
    expect(checkKind(pr(pass: 3)), CheckKind.passed);
    expect(checkKind(pr(pass: 2, pend: 1)), CheckKind.pending);
    expect(checkKind(pr(pass: 2, fail: 1, pend: 1)), CheckKind.failed, reason: 'a failure wins over pending');
    expect(checkKind(pr()), CheckKind.none);
    expect(checkColor(Tokens.light, CheckKind.passed), const Color(0xFF1A7F37));
    expect(checkColor(Tokens.light, CheckKind.failed), const Color(0xFFCF222E));
    expect(checkColor(Tokens.light, CheckKind.pending), const Color(0xFF9A6700));
    expect(checkColor(Tokens.dark, CheckKind.passed), const Color(0xFF3FB950));
    expect(checkColor(Tokens.dark, CheckKind.failed), const Color(0xFFF85149));
    expect(checkColor(Tokens.dark, CheckKind.pending), const Color(0xFFD29922));
  });
}
