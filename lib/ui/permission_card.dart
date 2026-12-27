import 'package:flutter/material.dart';

import '../data/needs_you.dart' show PermissionAsk;
import 'kit.dart' show navMouse;
import 'link_button.dart';
import 'status_shape.dart';
import 'theme.dart';

export '../data/needs_you.dart' show PermissionAsk;

/// The command (or tool call) a request is about: the dark code block every permission request shows. [maxLines] clips it
/// to a few lines (the banner); without it a long command scrolls inside [maxHeight].
class PermissionCode extends StatelessWidget {
  const PermissionCode(this.text, {super.key, this.maxHeight = 140, this.maxLines, this.mono12 = true});
  final String text;
  final double maxHeight;
  final int? maxLines;
  final bool mono12;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final style = mono12 ? mono(context, size: kCode, color: k.ink) : TextStyle(fontSize: kText, height: 1.4, color: k.ink);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: k.surface, border: Border.all(color: k.border), borderRadius: BorderRadius.circular(kCardRadius)),
      child: maxLines != null
          ? Text(text, maxLines: maxLines, overflow: TextOverflow.ellipsis, style: style)
          : ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: SingleChildScrollView(child: Text(text, style: style)),
            ),
    );
  }
}

/// "wants to run a command", "asked 3 questions": what a waiting seat wants.
String wantsPhrase(PermissionAsk ask, {int questions = 0}) {
  if (questions > 1) return 'asked $questions questions';
  if (questions == 1) return 'asked a question';
  if (!ask.isPermission) {
    return ask.detail == 'Asked you to pick an option' ? 'asked you to pick an option' : 'is waiting for you';
  }
  return switch (ask.tool) {
    'Bash' => 'wants to run a command',
    'Edit' || 'Write' || 'MultiEdit' || 'NotebookEdit' => 'wants to edit a file',
    'WebFetch' => 'wants to fetch a page',
    null => 'needs approval',
    final t => 'wants to use $t',
  };
}

/// The one request card, in Needs you and in Chat: an amber header saying who wants what, where and how long ago, then
/// [child] (the command or question and its answers). [done]: answered, no longer amber.
class RequestCard extends StatelessWidget {
  const RequestCard({
    super.key,
    required this.title,
    required this.child,
    this.where,
    this.age,
    this.done = false,
    this.margin = EdgeInsets.zero,
    this.semanticsLabel,
    this.scrolls = false,
    this.bounded = false,
    this.mark,
  });
  final String title;

  /// After the title: the main agent's star.
  final Widget? mark;

  /// Under a height limit too short for the card (a phone with its keyboard up): the header stays and the body scrolls from its
  /// foot, where the answers are. Needs a bounded height.
  final bool scrolls;

  /// Under a height limit with room: the header stays and the body takes the rest ([PermissionCard] scrolls its command in it).
  final bool bounded;
  final String? where;
  final String? age;
  final bool done;
  final Widget child;
  final EdgeInsets margin;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return Semantics(
      container: true,
      label: semanticsLabel ?? title,
      child: Container(
        margin: margin,
        decoration: BoxDecoration(
          color: done ? k.surface : k.waitFill,
          border: Border.all(color: done ? k.border : k.waitLine),
          borderRadius: BorderRadius.circular(kCardRadius),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(children: [
              // The card's one status mark: swapping it for an icon is a change here only.
              if (!done) ...[const StatusShape(Status.needsYou, size: 20, semantics: false), const SizedBox(width: 10)],
              Expanded(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Flexible(child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: done ? null : k.wait))),
                    if (mark != null) mark!,
                  ]),
                  if (where != null && where!.isNotEmpty)
                    Text(where!, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kSmall, color: k.muted)),
                ]),
              ),
              if (age != null) ...[const SizedBox(width: 8), Text(age!, style: metaText(context, color: done ? k.muted : k.wait))],
            ]),
          ),
          if (scrolls)
            Flexible(child: SingleChildScrollView(reverse: true, padding: const EdgeInsets.all(12), child: child))
          else if (bounded)
            Flexible(child: Padding(padding: const EdgeInsets.all(12), child: child))
          else
            Padding(padding: const EdgeInsets.all(12), child: child),
        ]),
      ),
    );
  }
}

/// Under a card's answers when one didn't go out: nothing was sent, so Retry sends the same answer again.
class NotSent extends StatelessWidget {
  const NotSent({super.key, required this.onRetry});
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(children: [
          Expanded(child: Text('Not sent', style: TextStyle(fontSize: kSmall, color: Tokens.of(context).removed))),
          TextButton(onPressed: onRetry, child: const Text('Retry')),
        ]),
      );
}

/// "Open agent" under a card that has no answer bar to carry it: the same link, at the right, with a full-height tap row.
class OpenAgent extends StatelessWidget {
  const OpenAgent({super.key, required this.onPressed, this.alone = false});
  final VoidCallback? onPressed;

  /// The link is the card's whole footer: with a mouse its box hugs it, so no blank band is left under it. A finger keeps the full 48
  /// box (17 above and below the link to land on). Beside a button it is centred in the button's height, as before.
  final bool alone;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: alone && navMouse() ? 18 : 2 * LinkButton.tapSlop() + 14,
        child: Align(alignment: alone && navMouse() ? Alignment.bottomRight : Alignment.centerRight, child: LinkButton('Open agent', onPressed: onPressed)),
      );
}

/// One permission request in the [RequestCard]: the command in a dark block, then [answer] (the shared answer bar).
/// [compact] is for a list or a detail pane: a shorter command.
class PermissionCard extends StatelessWidget {
  const PermissionCard({
    super.key,
    required this.who,
    required this.ask,
    required this.answer,
    this.note,
    this.where,
    this.age,
    this.compact = false,
    this.blast,
    this.margin = EdgeInsets.zero,
    this.semanticsLabel,
    this.scrolls = false,
    this.bounded = false,
  });
  final String who;
  final bool scrolls, bounded;
  final PermissionAsk ask;
  final Widget answer;

  /// What the agent said the call is for (a Bash description).
  final String? note;
  final String? where;
  final String? age;
  final bool compact;

  /// The "Blast radius" row under the command (Chat's dock; not the seat sheet).
  final Widget? blast;
  final EdgeInsets margin;

  /// What a screen reader says for the card; defaults to the header's line.
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final title = '$who ${wantsPhrase(ask)}';
    return RequestCard(
      title: title,
      where: where,
      age: age,
      margin: margin,
      scrolls: scrolls,
      bounded: bounded,
      semanticsLabel: semanticsLabel ?? 'Permission request: $title',
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (note != null && note!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(note!, style: TextStyle(fontSize: kSmall, color: k.muted), maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
        // Bounded: the header, the command and the answers stay in view (a Not sent with Retry and the note after a Deny & tell it
        // are among the answers); only the Blast radius list gives way, and scrolls.
        PermissionCode(ask.detail, maxHeight: compact ? 90 : 140),
        if (blast != null) bounded ? Flexible(child: blast!) : blast!,
        const SizedBox(height: 12),
        answer,
      ]),
    );
  }
}
