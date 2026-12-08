import 'package:flutter/material.dart';

import 'kit.dart' show navMouse;
import 'theme.dart';

/// The one way to answer a permission request, the same on every screen (Needs you, chat, details, banner): Deny ·
/// Always · Allow once (filled), 36 tall with a mouse and 48 on touch. On a phone-width card they share the width, with
/// the scope of Always under them; on a wide one they sit together at the left, Always names its scope, and Open agent
/// is at the right. Then one row of small text actions. A null callback hides that answer.
class AnswerBar extends StatelessWidget {
  const AnswerBar({
    super.key,
    required this.onAllow,
    required this.onDeny,
    this.onAlways,
    this.alwaysScope,
    this.onDenyWithNote,
    this.onAllowAuto,
    this.onOpen,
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

  /// "Open agent": the real conversation.
  final VoidCallback? onOpen;

  /// Disables the buttons while an answer is on its way.
  final bool busy;

  /// Smaller buttons for list rows (Deny · Allow only).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final text = TextStyle(fontFamily: fontMono, fontSize: kText, fontWeight: FontWeight.w600);
    final mouse = navMouse();
    final size = ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(0, mouse ? 36 : 48)));
    Widget outlined(String label, VoidCallback? on) => OutlinedButton(
          onPressed: busy ? null : on,
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            textStyle: text,
            side: BorderSide(color: k.border),
          ).merge(compact ? compactAction : size),
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        );
    // A third of a phone has no room for side padding: "Allow once" would wrap.
    Widget allow(double side) => FilledButton(
          onPressed: busy ? null : onAllow,
          style: FilledButton.styleFrom(padding: EdgeInsets.symmetric(horizontal: side), textStyle: text)
              .merge(compact ? compactAction : size),
          child: Text(compact ? 'Allow' : 'Allow once'),
        );
    if (compact) {
      return Row(mainAxisSize: MainAxisSize.min, children: [
        outlined('Deny', onDeny),
        const SizedBox(width: 6),
        allow(4),
      ]);
    }
    final links = [
      if (onDenyWithNote != null) ('Deny & tell it instead…', onDenyWithNote),
      if (onAllowAuto != null) ('Allow & switch to auto', onAllowAuto),
    ];
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth > ButtonRow.wide;
      final scoped = onAlways != null && alwaysScope != null;
      final open = onOpen == null ? null : _Link('Open agent', onOpen);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (wide)
          Row(children: [
            Expanded(
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                outlined('Deny', onDeny),
                if (onAlways != null) outlined(scoped ? 'Always allow “$alwaysScope”' : 'Always', onAlways),
                allow(16),
              ]),
            ),
            if (open != null) ...[const SizedBox(width: 12), open],
          ])
        else
          ButtonRow(left: [outlined('Deny', onDeny), if (onAlways != null) outlined('Always', onAlways)], right: allow(4)),
        if (!wide && scoped)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Always allows “$alwaysScope”', style: TextStyle(fontSize: kSmall, color: k.muted)),
          ),
        if (links.isNotEmpty || (!wide && open != null))
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Wrap(spacing: 12, children: [
              for (final (label, on) in links) _Link(label, busy ? null : on),
              if (!wide && open != null) open,
            ]),
          ),
      ]);
    });
  }
}

/// A card's buttons: on a narrow card (a phone) they share its width, [left] ones and the [right] one (the one that goes ahead,
/// [rightFlex] times as wide); on a wide one they keep their size (140 and 160) and hug the edges: the others at the left, the
/// one that goes ahead at the right, not stretched across the card.
class ButtonRow extends StatelessWidget {
  const ButtonRow({super.key, required this.left, required this.right, this.rightFlex = 1});
  final List<Widget> left;
  final Widget right;
  final int rightFlex;

  /// Wider than this a card is not a phone's.
  static const wide = 480.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final spread = box.maxWidth <= wide;
        return Row(children: [
          for (final b in left) ...[
            if (spread) Expanded(child: b) else SizedBox(width: 140, child: b),
            const SizedBox(width: 8),
          ],
          if (spread) Expanded(flex: rightFlex, child: right) else ...[const Spacer(), SizedBox(width: 160, child: right)],
        ]);
      });
}

class _Link extends StatelessWidget {
  const _Link(this.label, this.onTap);
  final String label;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          padding: EdgeInsets.zero,
          textStyle: TextStyle(
              fontFamily: fontMono, fontSize: kSmall, fontWeight: FontWeight.w500, decoration: TextDecoration.underline)).merge(compactAction),
        child: Text(label),
      );
}
