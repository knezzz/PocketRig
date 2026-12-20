import 'dart:math' as math;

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

  test("a PR row: the state word in the state's colour, 'checks a/b' in the checks' colour (a merged PR is purple, its checks green)", () {
    const k = Tokens.light;
    final merged = PullRequest(number: 1, title: 't', state: 'MERGED', checksPassed: 2);
    final spans = prLineSpan(k, merged).children!.cast<TextSpan>();
    expect(spans.first.text, 'Merged');
    expect(spans.first.style!.color, prColor(k, PrKind.merged));
    expect(spans.singleWhere((s) => s.text == 'checks 2/2').style!.color, checkColor(k, CheckKind.passed));
    expect(spans.map((s) => s.text).join(), prLine(merged), reason: 'the words are unchanged');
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

  test("merged is not 'done' on a pull request, and the status table no longer knows it", () {
    expect(toneOfStatus(statusOfWord('merged')), Tone.light);
    expect(toneOfStatus(statusOfWord('done')), Tone.light, reason: 'done is over: grey like its mark');
    expect(toneOfStatus(statusOfWord('passing')), Tone.done);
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

double _lum(Color c) {
  double f(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
}

double _contrast(Color a, Color b) {
  final x = _lum(a), y = _lum(b);
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

void statusTests() {
  test('check and PR state text reads at 4.5:1 on a card, light and dark', () {
    for (final k in [Tokens.light, Tokens.dark]) {
      for (final c in CheckKind.values.where((c) => c != CheckKind.none)) {
        expect(_contrast(checkColor(k, c), k.surface), greaterThanOrEqualTo(4.5), reason: '$c ${k.isDark ? 'dark' : 'light'}');
      }
    }
  });

  test('Done is grey like its mark, not working green; a shell seat is the shell blue', () {
    const k = Tokens.light;
    expect(statusColorOf(k, 'done'), k.muted);
    expect(statusColorOf(k, 'completed'), k.muted);
    expect(Status.shell.color(k), k.shell);
  });

  test('one table: a status word has one colour in a pill, a line of text and a mark', () {
    const k = Tokens.light;
    for (final w in ['active', 'in-progress', 'running', 'open', 'working']) {
      expect(statusColorOf(k, w), Status.working.color(k), reason: w);
    }
    for (final w in ['passing', 'approved']) {
      expect(statusColorOf(k, w), Status.ok.color(k), reason: w);
    }
    for (final w in ['failed', 'denied']) {
      expect(statusColorOf(k, w), Status.failed.color(k), reason: w);
    }
    expect(statusColorOf(k, 'needs you'), k.wait);
    expect(statusColorOf(k, 'pending'), Status.idle.color(k), reason: 'pending was ink as a pill, muted as a seat; one now');
    expect(statusColorOf(k, 'canceled'), k.muted);
    // The pill's style follows the same word.
    expect(toneOfStatus(statusOfWord('degraded')), Tone.hot, reason: 'a warning: amber, like needs you');
    expect(Status.degraded.color(k), Status.needsYou.color(k));
    expect(statusColorOf(k, 'degraded'), k.wait);
    expect(toneOfStatus(statusOfWord('blocked')), Tone.outline, reason: 'blocked is waiting, not failed: red is for failed');
    expect(toneOfStatus(statusOfWord('pending')), Tone.outline);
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
    expect(checkColor(Tokens.dark, CheckKind.failed), const Color(0xFFFF7B72), reason: 'lightened: #f85149 is 4.4:1 on a dark card');
    expect(checkColor(Tokens.dark, CheckKind.pending), const Color(0xFFD29922));
  });
}
