import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/git_status.dart';
import '../../data/rig_git.dart';
import '../../main.dart' show AppScope;
import '../../models.dart';
import '../chat/git_cards.dart' show showGitSheet;
import '../host_color.dart' show hostOverline;
import '../rig_screen.dart' show RigStatusLine;
import '../theme.dart';
import '../worktree_chip.dart';

/// The line under a rig's title, the same in every rig view (its page, its tiles, its chat), so nothing moves when you switch:
/// project · host · [branch chip ↑↓ · N changed · PR #n state ↗ ● checks a/b] · N agents. Left-aligned and wrapping. The branch
/// is the checkout of the rig's primary folder, read once per rig ([RigGit]); with no git reading the worktree chip stays.
class RigSubLine extends StatefulWidget {
  const RigSubLine({super.key, required this.rig, required this.seats, required this.projectName, this.tight = false});
  final Rig rig;
  final List<Seat> seats;
  final String projectName;

  /// No padding: it sits right under a title (the Mac's rig bar), not above a tab strip.
  final bool tight;

  @override
  State<RigSubLine> createState() => _RigSubLineState();
}

class _RigSubLineState extends State<RigSubLine> {
  RigGit? _feed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final host = AppScope.of(context).active;
    final cwd = RigWithSeats(widget.rig, widget.seats).primaryCwd;
    final next = host == null || cwd == null ? null : RigGit.of(host, cwd);
    if (!identical(next, _feed)) {
      _feed?.unlisten();
      _feed = next?..listen();
    }
  }

  @override
  void didUpdateWidget(RigSubLine old) {
    super.didUpdateWidget(old);
    if (RigWithSeats(old.rig, old.seats).primaryCwd != RigWithSeats(widget.rig, widget.seats).primaryCwd) didChangeDependencies();
  }

  @override
  void dispose() {
    _feed?.unlisten();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final host = AppScope.of(context).active;
    final cwd = RigWithSeats(widget.rig, widget.seats).primaryCwd;
    final renamed = host?.rigNames[widget.rig.name] != null;
    final muted = headerSubLineStyle(context);
    return ValueListenableBuilder<GitStatus?>(
        valueListenable: _feed ?? ValueNotifier<GitStatus?>(null),
        builder: (context, git, _) => HeaderSubLine(tight: widget.tight, children: [
          Text([widget.projectName, if (renamed) widget.rig.name].join(' · '), style: muted),
          if (host != null) hostOverline(host, muted),
          if (git != null && git.branch != null)
            _GitGroup(git)
          else if (cwd != null)
            WorktreeChip(worktreeName(cwd) ?? 'main'),
          if (widget.rig.status != 'running') RigStatusLine(widget.rig),
        ]),
    );
  }
}

/// The muted line under a page title in the header (the rig's, the project's): left-aligned, wrapping, 12 mono.
class HeaderSubLine extends StatelessWidget {
  const HeaderSubLine({super.key, required this.children, this.tight = false});
  final List<Widget> children;
  final bool tight;

  @override
  Widget build(BuildContext context) => Padding(
        padding: tight ? EdgeInsets.zero : const EdgeInsets.fromLTRB(4, 0, 0, 12),
        child: Wrap(spacing: 8, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: children),
      );
}

TextStyle headerSubLineStyle(BuildContext context) => mono(context, size: kSmall, color: Tokens.of(context).muted);

/// [text]'s width in [style], at the text scale in force.
double _textW(BuildContext context, String text, TextStyle style) => (TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout())
        .width;

/// The branch and what is on it: the chip, ↑↓, N changed (these open the folder status sheet), then the PR with its checks
/// as one unit (it opens the PR in the browser). No PR is not an error: nothing is said.
///
/// A narrow line gives way by priority, not all at once: the branch chip ellipsizes down to about 6 characters; then N changed
/// goes, then the PR's state word and its checks words (the dot stays), then ↑↓. 'PR #N' is never cut, and the chip never draws
/// empty.
class _GitGroup extends StatelessWidget {
  const _GitGroup(this.git);
  final GitStatus git;

  static const _gap = 10.0, _chipPad = 6.0;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final muted = mono(context, size: kSmall, color: k.muted);
    final ink = mono(context, size: kSmall, color: k.ink);
    final pr = git.pr;
    final branch = git.branch!;
    final ahead = git.upstream != null && git.ahead + git.behind > 0
        ? [if (git.ahead > 0) '↑${git.ahead}', if (git.behind > 0) '↓${git.behind}'].join(' ')
        : (git.upstream == null ? 'not pushed' : null);
    final changed = git.changedFiles > 0 ? '${git.changedFiles} changed' : null;
    return LayoutBuilder(builder: (context, box) {
      final room = box.maxWidth;
      double w(String t) => _textW(context, t, ink);
      final chipFull = w(branch) + 2 * _chipPad + 2;
      final chipMin = branch.length <= 6 ? chipFull : w('${branch.substring(0, 6)}…') + 2 * _chipPad + 2;
      // What goes first: N changed, then ↑↓ (the PR's words give way inside its own unit, which wraps to its own line).
      final aheadW = ahead == null ? 0.0 : _gap + w(ahead);
      final changedW = changed == null ? 0.0 : _gap + w(changed);
      final showChanged = changed != null && chipMin + aheadW + changedW <= room;
      final showAhead = ahead != null && chipMin + aheadW <= room;
      final branchUnit = Semantics(
        button: true,
        hint: 'Show folder status',
        child: InkWell(
          borderRadius: BorderRadius.circular(kRadius),
          onTap: () => showGitSheet(context, git),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(
              child: ConstrainedBox(
                // Never under ~6 characters (or the line's width), so it never draws as an empty box.
                constraints: BoxConstraints(minWidth: chipMin < room ? chipMin : room, maxWidth: 220),
                child: DecoratedBox(
                  decoration: BoxDecoration(border: Border.all(color: k.border), borderRadius: BorderRadius.circular(kRadius)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: _chipPad),
                    child: Text(branch, maxLines: 1, overflow: TextOverflow.ellipsis, style: ink),
                  ),
                ),
              ),
            ),
            if (showAhead) ...[const SizedBox(width: _gap), Text(ahead, maxLines: 1, style: muted)],
            if (showChanged) ...[const SizedBox(width: _gap), Text(changed, maxLines: 1, style: ink)],
          ]),
        ),
      );
      return Wrap(spacing: _gap, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
        branchUnit,
        if (pr != null) _PrLink(pr, room: room),
      ]);
    });
  }
}

class _PrLink extends StatelessWidget {
  const _PrLink(this.pr, {required this.room});
  final PullRequest pr;

  /// The line's width: the state word, then the checks words, are left out when the whole PR would not fit in it.
  final double room;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final state = pr.isDraft && pr.state == 'OPEN' ? 'draft' : pr.state.toLowerCase();
    final open = pr.state == 'OPEN' && !pr.isDraft;
    final failing = pr.checksFailed > 0;
    final showChecks = pr.state == 'OPEN' && pr.checksTotal > 0;
    final dot = failing ? k.removed : (pr.checksPending > 0 ? k.muted : k.added);
    final checks = 'checks ${pr.checksPassed}/${pr.checksTotal}';
    final url = pr.url;
    final ink = mono(context, size: kSmall, color: k.ink);
    double w(String t) => _textW(context, t, ink);
    final base = w('PR #${pr.number}') + 4 + 11 + (showChecks ? 6 + 7 : 0);
    final stateW = 6 + w(state), checksW = showChecks ? 5 + w(checks) : 0.0;
    // The state word goes first, then the checks words.
    final showState = base + stateW + checksW <= room;
    final showChecksWords = showChecks && base + checksW <= room;
    return Semantics(
      button: true,
      link: true,
      label: 'Pull request ${pr.number}, $state${showChecks ? ', $checks' : ''}',
      onTap: url == null ? null : () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(kRadius),
        onTap: url == null ? null : () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text('PR #${pr.number}', maxLines: 1, style: url == null ? ink : mono(context, size: kSmall, color: k.accent)),
          if (showState) ...[
            const SizedBox(width: 6),
            Text(state, maxLines: 1, style: mono(context, size: kSmall, color: open ? k.ink : k.muted)),
          ],
          const SizedBox(width: 4),
          Icon(Icons.north_east, size: 11, color: k.muted),
          if (showChecks) ...[
            const SizedBox(width: 6),
            DecoratedBox(decoration: BoxDecoration(color: dot, shape: BoxShape.circle), child: const SizedBox(width: 7, height: 7)),
            if (showChecksWords) ...[
              const SizedBox(width: 5),
              Text(checks, maxLines: 1, style: mono(context, size: kSmall, color: failing ? k.removed : k.muted)),
            ],
          ],
        ]),
      ),
    );
  }
}
