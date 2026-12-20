import 'package:flutter/material.dart';

import '../data/git_status.dart';
import 'theme.dart';

/// A pull request's state as GitHub shows it: draft is an open PR marked draft.
enum PrKind { open, draft, merged, closed }

PrKind prKind(PullRequest pr) => switch (pr.state.toUpperCase()) {
      'MERGED' => PrKind.merged,
      'CLOSED' => PrKind.closed,
      _ => pr.isDraft ? PrKind.draft : PrKind.open,
    };

String prWord(PrKind kind) => switch (kind) { PrKind.open => 'Open', PrKind.draft => 'Draft', PrKind.merged => 'Merged', PrKind.closed => 'Closed' };

/// GitHub's own colours (Primer: fg.success, neutral, done, danger), for the state as text. Only pull request state uses them;
/// every other status keeps the app's own ([toneOfStatus]).
Color prColor(Tokens k, PrKind kind) => k.isDark
    ? switch (kind) { PrKind.open => const Color(0xFF3FB950), PrKind.draft => const Color(0xFF8B949E), PrKind.merged => const Color(0xFFA371F7), PrKind.closed => const Color(0xFFF85149) }
    : switch (kind) { PrKind.open => const Color(0xFF1A7F37), PrKind.draft => const Color(0xFF6E7781), PrKind.merged => const Color(0xFF8250DF), PrKind.closed => const Color(0xFFCF222E) };

/// GitHub's state-label fills (white text on them), for the state as a pill.
Color prFill(Tokens k, PrKind kind) => k.isDark
    ? switch (kind) { PrKind.open => const Color(0xFF238636), PrKind.draft => const Color(0xFF6E7681), PrKind.merged => const Color(0xFF8957E5), PrKind.closed => const Color(0xFFDA3633) }
    : switch (kind) { PrKind.open => const Color(0xFF1F883D), PrKind.draft => const Color(0xFF6E7781), PrKind.merged => const Color(0xFF8250DF), PrKind.closed => const Color(0xFFCF222E) };

/// [prLine] as text: the state word in its GitHub colour, 'checks a/b' in the checks' own colour, the rest in [style].
TextSpan prLineSpan(Tokens k, PullRequest pr, {TextStyle? style}) {
  final kind = prKind(pr), line = prLine(pr), cut = line.indexOf(' · ');
  final word = cut < 0 ? line : line.substring(0, cut), rest = cut < 0 ? '' : line.substring(cut);
  final checks = 'checks ${pr.checksPassed}/${pr.checksTotal}', at = pr.checksTotal > 0 ? rest.indexOf(checks) : -1;
  return TextSpan(style: style, children: [
    TextSpan(text: word, style: TextStyle(color: prColor(k, kind))),
    if (at < 0) TextSpan(text: rest) else ...[
      TextSpan(text: rest.substring(0, at)),
      TextSpan(text: checks, style: TextStyle(color: checkColor(k, checkKind(pr)))),
      TextSpan(text: rest.substring(at + checks.length)),
    ],
  ]);
}

/// A pull request's checks as GitHub shows them: success green, failure red, pending amber.
enum CheckKind { passed, failed, pending, none }

CheckKind checkKind(PullRequest pr) => pr.checksFailed > 0
    ? CheckKind.failed
    : pr.checksPending > 0
        ? CheckKind.pending
        : pr.checksTotal > 0
            ? CheckKind.passed
            : CheckKind.none;

/// Primer's check colours (fg.success, fg.danger, fg.attention), light and dark; no checks is the faint grey.
Color checkColor(Tokens k, CheckKind kind) => switch (kind) {
      CheckKind.passed => prColor(k, PrKind.open),
      // Primer's danger red, lightened in dark (#f85149 reads 4.4:1 on a card; #ff7b72 5.9:1).
      CheckKind.failed => k.isDark ? const Color(0xFFFF7B72) : prColor(k, PrKind.closed),
      CheckKind.pending => k.isDark ? const Color(0xFFD29922) : const Color(0xFF9A6700),
      CheckKind.none => k.faint,
    };
