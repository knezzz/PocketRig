import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/host_store.dart' show isDesktop;
import '../answer_bar.dart';
import '../permission_card.dart';
import '../theme.dart';
import 'session_pills.dart' show chatGutter;

/// The keys that answer a pending permission on desktop: ⌘↵ (Ctrl+↵ off a
/// Mac) allows once, Esc denies.
String get permissionKeysHint =>
    defaultTargetPlatform == TargetPlatform.macOS ? '⌘↵ allow · esc deny' : 'ctrl+↵ allow · esc deny';

/// A pending permission above the message field: the request card with the one [AnswerBar].
/// On desktop it takes focus when nothing else has it, so ⌘↵ / Ctrl+↵ allows and Esc denies. It says so only while it
/// has focus: typing in the message field, those keys don't answer.
class PermissionDock extends StatelessWidget {
  const PermissionDock({
    super.key,
    required this.who,
    required this.ask,
    required this.question,
    required this.onAllow,
    required this.onDeny,
    this.note,
    this.where,
    this.age,
    this.onRetry,
    this.onAlways,
    this.onDenyWithNote,
    this.onAllowAuto,
    this.desktop,
    this.blast,
    this.short = false,
  });

  /// The "Blast radius" row for a risky command, under the command.
  final Widget? blast;

  /// A short pane: no key hint row, and "Deny & tell it instead…" on the buttons' row, so the command and the answers fit together.
  final bool short;

  /// The seat's name, for the band: "lead wants to run".
  final String who;
  final PermissionAsk ask;

  /// "Allow lead to run this command?", read out for screen readers.
  final String question;

  /// What the agent said the call is for (a Bash description).
  final String? note;

  /// "studio-mac, ~/code/shop-web", and how long it has waited.
  final String? where;
  final String? age;

  /// Set when the last answer didn't go out.
  final VoidCallback? onRetry;
  final VoidCallback onAllow;
  final VoidCallback onDeny;
  final VoidCallback? onAlways;
  final VoidCallback? onDenyWithNote;
  final VoidCallback? onAllowAuto;

  /// Keyboard shortcuts and their hint; defaults to [isDesktop].
  final bool? desktop;

  /// The height the pinned parts need (measured: header, the command, the Blast radius label with its list closed, the answers, the
  /// card's margins), plus up to two lines of note: below it the card can't hold them and the body scrolls from the answers.
  double _roomForCard(double width) =>
      (short ? (width > ButtonRow.wide ? 240 : 260) : 300) + (note != null && note!.isNotEmpty ? 40 : 0);

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) => _build(context, box.maxHeight, box.maxWidth));

  Widget _build(BuildContext context, double room, double width) {
    final k = Tokens.of(context);
    final keys = desktop ?? isDesktop;
    final bar = AnswerBar(
      onAllow: onAllow,
      onDeny: onDeny,
      onAlways: onAlways,
      alwaysScope: ask.alwaysScope,
      onDenyWithNote: onDenyWithNote,
      short: short,
      onAllowAuto: onAllowAuto,
      askKey: (ask.tool, ask.detail, question),
    );
    final card = PermissionCard(
      who: who,
      ask: ask,
      note: note,
      blast: blast,
      // Under a height limit (the chat's): the header stays; with room only the Blast radius list scrolls, else all scrolls from the answers.
      bounded: room.isFinite && room >= _roomForCard(width),
      scrolls: room.isFinite && room < _roomForCard(width),
      semanticsLabel: 'Permission request: $question',
      margin: const EdgeInsets.fromLTRB(chatGutter, 8, chatGutter, 12),
      where: where,
      age: age,
      answer: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        bar,
        if (onRetry != null) NotSent(onRetry: onRetry),
        if (keys && !short)
          Builder(
            // Hidden, not removed: the card keeps its height as focus moves.
            builder: (context) => Visibility(
              visible: Focus.of(context).hasFocus,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(permissionKeysHint, textAlign: TextAlign.end, style: TextStyle(fontSize: kSmall, color: k.muted)),
              ),
            ),
          ),
      ]),
    );
    if (!keys) return card;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): onAllow,
        const SingleActivator(LogicalKeyboardKey.enter, control: true): onAllow,
        const SingleActivator(LogicalKeyboardKey.numpadEnter, meta: true): onAllow,
        const SingleActivator(LogicalKeyboardKey.numpadEnter, control: true): onAllow,
        const SingleActivator(LogicalKeyboardKey.escape): onDeny,
      },
      child: Focus(autofocus: true, skipTraversal: true, child: card),
    );
  }
}
