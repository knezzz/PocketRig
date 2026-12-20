import 'package:flutter/material.dart';
import '../../data/git_status.dart';
import '../answer_bar.dart';
import '../kit.dart';
import '../pr_colors.dart';
import '../theme.dart';

/// "63 changed · 6 to push · 5 behind · main": the counts first, the branch last, so an ellipsis takes the branch and never
/// cuts a count.
String worktreeLine(Worktree w) =>
    [...w.pushState.split(' · ').reversed.where((p) => p.isNotEmpty), w.branch ?? 'detached HEAD'].join(' · ');

/// A worktree card's header, in the section-header style: its name and a hairline, "branch · push state", the PR
/// line and its ⋯ actions.
class WorktreeHead extends StatelessWidget {
  const WorktreeHead({
    super.key,
    required this.title,
    required this.main,
    this.worktree,
    this.pr,
    this.busy = false,
    this.onOpen,
    this.onMenu,
  });
  final String title;
  final bool main;
  final Worktree? worktree;
  final PullRequest? pr;
  final bool busy;
  final VoidCallback? onOpen;
  final VoidCallback? onMenu;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final w = worktree;
    final pr = this.pr;
    // A section header, not a row: no fill, the name then a hairline; the ⋯ stays at the right.
    return Semantics(
      header: true,
      child: InkWell(
        onTap: onOpen,
        onLongPress: onMenu,
        onSecondaryTap: onMenu,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            // 44 at the right: the team rows' ⋯ has their 44 px view button after it, and this ⋯ lines up with it.
            padding: const EdgeInsets.fromLTRB(14, 4, 44, 4),
            // Stretched, so the hairline fills up to the ⋯ in the rig rows' right column.
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              GroupHeader(
                icon: main ? Icons.home_outlined : Icons.call_split,
                title: title,
                trailing: busy
                    ? const SizedBox(
                        width: 48,
                        height: 44,
                        child: Center(
                            child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))))
                    : onMenu != null
                        ? IconButton(
                            tooltip: 'Worktree actions',
                            icon: const Icon(Icons.more_horiz, size: 20),
                            onPressed: onMenu,
                          )
                        : null,
              ),
              if (w != null)
                Padding(
                  padding: const EdgeInsets.only(left: 20, top: 2),
                  child: Text(
                      [worktreeLine(w), if (pr == null) 'no PR'].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: metaText(context)),
                ),
              if (pr != null)
                Padding(
                  padding: const EdgeInsets.only(left: 20, top: 2),
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: 'PR #${pr.number}', style: metaText(context, color: k.ink)),
                      TextSpan(
                        style: TextStyle(fontSize: 11, color: pr.checksFailed > 0 ? checkColor(k, CheckKind.failed) : k.muted),
                        children: [
                          TextSpan(text: '  ${pr.checksFailed > 0 ? '${pr.checksFailed} failing · ' : ''}'),
                          prLineSpan(k, pr),
                        ],
                      ),
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// A row in Needs you: who and what it asks; a permission is answered here (Deny · Allow), a question opens
/// the seat (Answer).
class NeedsRow extends StatelessWidget {
  const NeedsRow({
    super.key,
    required this.title,
    required this.detail,
    required this.code,
    required this.onOpen,
    required this.permission,
    required this.busy,
    required this.onAllow,
    required this.onDeny,
  });
  final String title;
  final String detail;
  final bool code;

  /// Null: nothing to open, so no tap and no Answer.
  final VoidCallback? onOpen;
  final bool permission;
  final bool busy;
  final VoidCallback onAllow;
  final VoidCallback onDeny;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return RowTile(
      minHeight: 56,
      padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
      onTap: onOpen,
      trailing: permission
          ? AnswerBar(compact: true, busy: busy, onAllow: onAllow, onDeny: onDeny)
          : onOpen == null
              ? null
              : OutlinedButton(
                  onPressed: onOpen,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    side: BorderSide(color: k.border)).merge(compactAction),
                  child: const Text('Answer'),
                ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        Text(detail,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: code ? mono(context, size: kSmall) : TextStyle(fontSize: kSmall, color: k.muted)),
      ]),
    );
  }
}

/// A pull request's checks at a glance: failed, still running, or passed.
/// The leading mark of a pull request row: its state in GitHub's colours (merged purple, open green, draft grey, closed red).
/// The checks result is the row's 'checks a/b' words, in their own colour ([prLineSpan]).
class PrStateIcon extends StatelessWidget {
  const PrStateIcon(this.pr, {super.key});
  final PullRequest pr;

  @override
  Widget build(BuildContext context) {
    final kind = prKind(pr);
    final icon = switch (kind) {
      PrKind.merged => Icons.call_merge,
      PrKind.closed => Icons.cancel_outlined,
      PrKind.open || PrKind.draft => Icons.call_split,
    };
    return Icon(icon, size: 18, color: prColor(Tokens.of(context), kind), semanticLabel: 'Pull request ${prWord(kind).toLowerCase()}');
  }
}
