import 'package:flutter/material.dart';

import 'action_rows.dart' show showActionRows;
import 'kit.dart' show navMouse;
import 'link_button.dart';
import 'theme.dart';

/// The touch height of a button in a row (not full width, so [sheetAction]'s infinite minimum width does not fit).
const _touchAction = ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(0, 48)));

/// The one way to answer a permission request, the same on every screen (Inbox, chat, details, banner): Deny · Always · Allow
/// once (filled) in three equal widths across the row, 32 tall with a mouse and 48 on touch, and a ⋯ at its right end for the
/// ways around it ("Allow & switch to auto" and the caller's [extras], such as Terminal and Open in chat); under them the scope
/// of Always and "Deny & tell it instead…", the second way to answer. A null callback hides that answer.
class AnswerBar extends StatelessWidget {
  const AnswerBar({
    super.key,
    required this.onAllow,
    required this.onDeny,
    this.onAlways,
    this.alwaysScope,
    this.onDenyWithNote,
    this.onAllowAuto,
    this.extras = const [],
    this.busy = false,
    this.compact = false,
  });

  final VoidCallback onAllow;
  final VoidCallback onDeny;
  final VoidCallback? onAlways;

  /// What "Always" covers, e.g. `npm run`; said under the buttons.
  final String? alwaysScope;
  final VoidCallback? onDenyWithNote;
  final VoidCallback? onAllowAuto;

  /// More small text actions on the same row (label, tap).
  final List<(String, VoidCallback?)> extras;

  /// Disables the buttons while an answer is on its way.
  final bool busy;

  /// Smaller buttons for list rows (Deny · Allow only).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final text = TextStyle(fontFamily: fontSans, fontSize: compact ? 13 : 14, fontWeight: FontWeight.w600);
    final mouse = navMouse();
    final size = mouse ? compactAction : _touchAction;
    Widget outlined(String label, VoidCallback? on) => OutlinedButton(
          onPressed: busy ? null : on,
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            textStyle: text,
            side: BorderSide(color: k.border),
          ).merge(compact ? compactAction : size),
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        );
    final allow = FilledButton(
      onPressed: busy ? null : onAllow,
      style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10), textStyle: text)
          .merge(compact ? compactAction : size),
      child: Text(compact ? 'Allow' : 'Allow once', maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis),
    );
    if (compact) {
      return Row(mainAxisSize: MainAxisSize.min, children: [
        outlined('Deny', onDeny),
        const SizedBox(width: 6),
        allow,
      ]);
    }
    final more = [
      if (onAllowAuto != null) (Icons.bolt_outlined, 'Allow & switch to auto', null, busy ? null : onAllowAuto),
      for (final (label, on) in extras)
        (label == 'Terminal' ? Icons.terminal_outlined : Icons.chat_bubble_outline, label.replaceAll(' ›', ''), null, busy ? null : on),
    ];
    final side = mouse ? 32.0 : 48.0;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        // Narrow (a phone's card): the three share the width, 2:2:3, so 'Allow once' has the room to stay one filled line.
        // Wide: Deny and Always keep their size at the left, Allow once at the right edge, none stretched.
        Expanded(child: ButtonRow(leftFlex: 2, rightFlex: 3, left: [outlined('Deny', onDeny), if (onAlways != null) outlined('Always', onAlways)], right: allow)),
        if (more.isNotEmpty) ...[
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'More ways to answer',
            onPressed: () => showActionRows(context, null, (items: more, danger: const [])),
            style: IconButton.styleFrom(minimumSize: Size(side, side), tapTargetSize: MaterialTapTargetSize.padded),
            icon: const Icon(Icons.more_horiz, size: 20),
          ),
        ],
      ]),
      if ((onAlways != null && alwaysScope != null) || onDenyWithNote != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            if (onAlways != null && alwaysScope != null)
              Text('Always allows “$alwaysScope”', style: TextStyle(fontSize: 12, color: k.muted)),
            if (onDenyWithNote != null) LinkButton('Deny & tell it instead…', onPressed: busy ? null : onDenyWithNote),
          ]),
        ),
    ]);
  }
}

/// A card's buttons: on a narrow card (a phone) they share its width, [left] ones and the [right] one (the one that goes ahead,
/// [rightFlex] times as wide); on a wide one they keep their size (140 and 160) and hug the edges: the others at the left, the
/// one that goes ahead at the right, not stretched across the card.
class ButtonRow extends StatelessWidget {
  const ButtonRow({super.key, required this.left, required this.right, this.leftFlex = 1, this.rightFlex = 1});
  final List<Widget> left;
  final Widget right;
  final int leftFlex;
  final int rightFlex;

  /// Wider than this a card is not a phone's.
  static const wide = 480.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final spread = box.maxWidth <= wide;
        return Row(children: [
          for (final b in left) ...[
            if (spread) Expanded(flex: leftFlex, child: b) else SizedBox(width: 140, child: b),
            const SizedBox(width: 8),
          ],
          if (spread) Expanded(flex: rightFlex, child: right) else ...[const Spacer(), SizedBox(width: 160, child: right)],
        ]);
      });
}
