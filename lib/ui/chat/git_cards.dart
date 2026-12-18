import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'diff_view.dart';
import '../desktop_shell.dart' show detailNavigator;
import '../../data/git_status.dart';
import '../../data/host_store.dart' show isDesktop;
import '../common.dart';
import '../kit.dart';
import '../pr_colors.dart';
import '../theme.dart';
import '../status_shape.dart';

/// The short git line under the chat header: branch, +/−, PR #n and its
/// checks. Tap for the folder status sheet.
class GitBar extends StatelessWidget {
  const GitBar({super.key, required this.git, required this.onTap, this.showBranch = true});
  final GitStatus git;
  final VoidCallback onTap;

  /// Off where the header already shows the branch as a chip.
  final bool showBranch;
  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final pr = git.pr;
    final delta = git.added + git.deleted == 0
        ? (git.changedFiles == 0 ? null : '${git.changedFiles} changed')
        : (git.deleted == 0 ? '+${git.added}' : '+${git.added} −${git.deleted}');
    final checks = pr == null || pr.checksTotal == 0
        ? null
        : (
            pr.checksFailed > 0 ? Status.failed : (pr.checksPending > 0 ? Status.idle : Status.ok),
            'checks ${pr.checksPassed}/${pr.checksTotal}'
          );
    final ahead = git.upstream != null && git.ahead + git.behind > 0;
    if (!showBranch && !ahead && delta == null && pr == null && checks == null) return const SizedBox.shrink();
    final failing = checks?.$1 == Status.failed;
    // One text, so a narrow line ends in an ellipsis instead of wrapping.
    final parts = <InlineSpan>[
      if (showBranch) TextSpan(text: git.branch ?? '?', style: TextStyle(color: k.ink)),
      if (ahead) TextSpan(text: [if (git.ahead > 0) '↑${git.ahead}', if (git.behind > 0) '↓${git.behind}'].join(' ')),
      if (delta != null)
        TextSpan(children: [
          for (final (i, d) in delta.split(' ').indexed)
            TextSpan(
                text: i == 0 ? d : ' $d',
                style: TextStyle(color: switch (d[0]) { '+' => k.added, '−' => k.removed, _ => k.muted })),
        ]),
      if (pr != null)
        TextSpan(children: [
          TextSpan(text: '· PR #${pr.number} '),
          TextSpan(text: prWord(prKind(pr)).toLowerCase(), style: TextStyle(color: prColor(k, prKind(pr)))),
        ]),
      if (checks case (_, final label))
        TextSpan(children: [
          WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: DecoratedBox(decoration: BoxDecoration(color: checkColor(k, checkKind(pr!)), shape: BoxShape.circle), child: const SizedBox(width: 7, height: 7))),
          TextSpan(text: ' $label', style: TextStyle(color: failing ? checkColor(k, CheckKind.failed) : null)),
        ]),
    ];
    return Semantics(
      button: true,
      hint: 'Show folder status',
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: isDesktop ? 24 : 36),
          child: Align(
            alignment: Alignment.centerLeft,
            heightFactor: 1,
            child: Text.rich(
              TextSpan(children: [for (final (i, p) in parts.indexed) ...[if (i > 0) const TextSpan(text: ' '), p]]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: mono(context, size: 11, color: k.muted),
            ),
          ),
        ),
      ),
    );
  }
}

/// Files changed in the seat's checkout: status letter, path, line delta. A tap calls [onOpen] with the file's full path (the diff
/// screen), or, with [onPick], [onPick] with its path in the repo (the wide Code tab shows the diff beside the list, and marks the
/// [selected] one). [showHeader] false leaves out its own 'N files changed' line (a section label above says it).
class ChangesCard extends StatelessWidget {
  const ChangesCard({super.key, required this.git, this.onOpen, this.onPick, this.selected, this.showHeader = true});
  final GitStatus git;
  final void Function(String path)? onOpen;
  final void Function(String path)? onPick;
  final String? selected;
  final bool showHeader;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final rows = git.changeRows;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Semantics(
        container: true,
        label: 'Changes',
        child: BorderedList(
          header: showHeader
              ? Row(children: [
                  Expanded(
                    child: Text('${rows.length} file${rows.length == 1 ? '' : 's'} changed',
                        style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600)),
                  ),
                  DeltaText('+${git.added} −${git.deleted}', size: 12),
                ])
              : null,
          children: [
            for (final (status, path, delta) in rows)
              ColoredBox(
                color: path == selected ? k.fill : Colors.transparent,
                child: RowTile(
                  minHeight: 44,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  onTap: onPick != null ? () => onPick!(path) : (git.root == null || onOpen == null ? null : () => onOpen!('${git.root}/$path')),
                  trailing: DeltaText(delta),
                  child: Row(children: [
                    SizedBox(width: 16, child: Text(status, style: mono(context))),
                    const SizedBox(width: 4),
                    Expanded(child: Text(path, style: mono(context, size: kSmall, color: k.ink), overflow: TextOverflow.ellipsis)),
                  ]),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A drawn dot (filled, or a ring) then a space: the app's mono font has no ring glyph (U+25CB), so a typed one is a box.
InlineSpan _dot(Color color, bool filled) => WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: Padding(
        padding: const EdgeInsets.only(right: 6),
        child: DecoratedBox(
            decoration: BoxDecoration(color: filled ? color : null, border: filled ? null : Border.all(color: color, width: 1.2), shape: BoxShape.circle),
            child: const SizedBox(width: 8, height: 8)),
      ),
    );

/// The branch's pull request: state, checks, review, and a link.
class PrCard extends StatelessWidget {
  const PrCard({super.key, required this.pr});
  final PullRequest pr;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final muted = TextStyle(fontSize: kSmall, color: k.muted, height: 1.5);
    final checks = pr.checksTotal == 0
        ? 'No checks'
        : 'Checks ${pr.checksPassed} of ${pr.checksTotal} passed'
            '${pr.checksPending > 0 ? ' · ${pr.checksPending} running' : ''}'
            '${pr.checksFailed > 0 ? ' · ${pr.checksFailed} failing' : ''}';
    final review = switch (pr.reviewDecision) {
      'APPROVED' => 'Approved',
      'CHANGES_REQUESTED' => 'Changes requested',
      'REVIEW_REQUIRED' => 'Review requested',
      _ => 'No review yet',
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Semantics(
        container: true,
        label: 'Pull request',
        child: Panel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(Icons.merge_type, size: 16, color: k.ink),
              const SizedBox(width: 8),
              Expanded(
                child: Text('#${pr.number} ${pr.title}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600)),
              ),
              const SizedBox(width: 8),
              Pill(prWord(prKind(pr)), fill: prFill(k, prKind(pr))),
            ]),
            const SizedBox(height: 8),
            Text.rich(TextSpan(children: [
              _dot(checkColor(k, checkKind(pr)), pr.checks == 'passing'),
              TextSpan(text: checks, style: TextStyle(color: pr.checksFailed > 0 ? checkColor(k, CheckKind.failed) : null)),
            ]), style: muted),
            Text.rich(TextSpan(children: [_dot(k.muted, pr.reviewDecision == 'APPROVED'), TextSpan(text: review)]), style: muted),
            if (pr.headRef != null && pr.baseRef != null) Text('${pr.headRef} → ${pr.baseRef}', style: muted),
            if (pr.url != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => launchUrl(Uri.parse(pr.url!), mode: LaunchMode.externalApplication),
                iconAlignment: IconAlignment.end,
                icon: const Icon(Icons.open_in_new, size: 14),
                label: const Text('Open pull request', style: TextStyle(fontWeight: FontWeight.w500)),
                style: sheetAction,
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

/// The folder's uncommitted changes and its branch's PR. These live in a
/// sheet, not the transcript, because git can't say which session made them.
Future<void> showGitSheet(BuildContext context, GitStatus git) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final rows = git.changeRows;
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              Text('Folder status', style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                'Uncommitted changes and the pull request for ${git.branch ?? 'this branch'}. '
                'They belong to the folder, whichever session made them.',
                style: TextStyle(fontSize: kText, color: Tokens.of(ctx).muted),
              ),
              const SizedBox(height: 8),
              if (rows.isNotEmpty)
                ChangesCard(
                  git: git,
                  onOpen: (path) => detailNavigator(context).push(MaterialPageRoute(
                    builder: (_) => DiffScreen(
                      root: git.root!,
                      path: path.substring(git.root!.length + 1),
                      untracked: git.untracked.contains(path.substring(git.root!.length + 1)),
                    ),
                  )),
                ),
              if (git.pr != null) PrCard(pr: git.pr!),
              if (rows.isEmpty && git.pr == null) const Text('No uncommitted changes and no pull request.'),
            ],
          ),
        );
      },
    );
