import 'package:flutter/material.dart';

import 'action_rows.dart' show ActionRow, showActionRows;
import 'kit.dart' show navMouse;
import 'link_button.dart';
import 'theme.dart';

/// The touch height of a button in a row (not full width, so [sheetAction]'s infinite minimum width does not fit).
const _touchAction = ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(0, 48)));

/// The mouse's row: 44 high like the canvas's ask card, not the 32 of a list's buttons.
const _mouseAction = ButtonStyle(
    padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)), minimumSize: WidgetStatePropertyAll(Size(44, 44)), tapTargetSize: MaterialTapTargetSize.padded);

/// The one way to answer a permission request, the same on every screen (Needs you, chat, details, banner): Deny · Always ·
/// Allow once (filled), 32 tall with a mouse and 48 on touch, and a ⋯ for "Allow & switch to auto". On a phone-width card the
/// three share the row, with the scope of Always under them; on a wide one they sit together at the left, Always names its
/// scope and Open agent is at the right. "Deny & tell it instead…" is the second way to answer. A null callback hides that answer.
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
    this.short = false,
    this.askKey,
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

  /// Little room for the bar (the Chat dock on a short pane): "Deny & tell it instead…" sits on the buttons' row where it fits,
  /// and the gap above the links is small. The buttons keep their size.
  final bool short;

  /// Names the ask this bar answers (its tool, command and when it began waiting): the ⋯ menu closes when it changes, and a
  /// row picked for another ask does nothing, so 'Allow & switch to auto' can never answer a different ask than it was opened for.
  final Object? askKey;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final text = TextStyle(fontFamily: fontText, fontSize: kText, fontWeight: FontWeight.w600);
    final mouse = navMouse();
    final size = mouse ? _mouseAction : _touchAction;
    Widget outlined(String label, VoidCallback? on, {double inset = 8}) => OutlinedButton(
          onPressed: busy ? null : on,
          style: OutlinedButton.styleFrom(
            padding: EdgeInsets.symmetric(horizontal: inset),
            textStyle: text,
            side: BorderSide(color: k.border),
          ).merge(compact ? compactAction : size),
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        );
    // A third of a phone has no room for side padding; wider, the button keeps its inset.
    Widget allow(double inset) => FilledButton(
          onPressed: busy ? null : onAllow,
          style: FilledButton.styleFrom(padding: EdgeInsets.symmetric(horizontal: inset), textStyle: text)
              .merge(compact ? compactAction : size),
          child: Text(compact ? 'Allow' : 'Allow once', maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis),
        );
    if (compact) {
      return Row(mainAxisSize: MainAxisSize.min, children: [
        outlined('Deny', onDeny),
        const SizedBox(width: 6),
        allow(4),
      ]);
    }
    final more = [
      if (onAllowAuto != null) (Icons.bolt_outlined, 'Allow & switch to auto', null, busy ? null : onAllowAuto),
    ];
    return LayoutBuilder(builder: (context, box) {
      // A 320 phone's bar (288, or a narrow window's) is too narrow for the ratio: the buttons are as wide as their words (10 px padding, 8 px gaps), the
      // ⋯ with the links. A 390 phone's (358) and the Mac keep the ratio.
      final tight = box.maxWidth < 290; // a mouse too: a narrow Mac window cut 'Deny' to 'D…' in the ratio
      final side = mouse ? 32.0 : 48.0;
      final wide = box.maxWidth > ButtonRow.wide;
      final scoped = onAlways != null && alwaysScope != null;
      final menu = more.isEmpty ? null : _MoreMenu(rows: more, askKey: askKey, side: side);
      final open = onOpen == null ? null : LinkButton('Open agent', onPressed: onOpen);
      final tell = onDenyWithNote == null ? null : LinkButton('Deny & tell it instead…', onPressed: busy ? null : onDenyWithNote);
      final onRow = short && wide && tell != null;
      final under = [
        if (!wide && scoped) Text('Always allows “$alwaysScope”', style: TextStyle(fontSize: kSmall, color: k.muted)),
        if (tell != null && !onRow) tell,
        // The three whole words leave no room for the ⋯ on a phone: it sits with the links.
        if (tight && menu != null) menu,
        if (!wide && open != null) open,
      ];
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (wide)
          Row(children: [
            Expanded(
              child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                outlined('Deny', onDeny),
                if (onAlways != null) outlined(scoped ? 'Always allow “$alwaysScope”' : 'Always', onAlways),
                allow(16),
                if (menu != null) menu,
                if (onRow) tell,
              ]),
            ),
            if (open != null) ...[const SizedBox(width: 12), open],
          ])
        else if (tight)
          Row(children: [
            outlined('Deny', onDeny, inset: 10),
            const SizedBox(width: 8),
            if (onAlways != null) ...[outlined('Always', onAlways, inset: 10), const SizedBox(width: 8)],
            allow(10),
          ])
        else
          Row(children: [
            // The three share the width 3:4:6, about their labels' lengths, so Allow once stays the widest.
            Expanded(child: ButtonRow(leftFlexes: const [3, 4], rightFlex: 6, left: [outlined('Deny', onDeny), if (onAlways != null) outlined('Always', onAlways)], right: allow(4))),
            if (menu != null) ...[const SizedBox(width: 8), menu],
          ]),
        if (under.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: short ? 4 : 12),
            child: Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: under),
          ),
      ]);
    });
  }
}

/// A card's buttons: on a narrow card (a phone) they share its width, [left] ones and the [right] one (the one that goes ahead,
/// [rightFlex] times as wide); on a wide one they keep their size (140 and 160) and hug the edges: the others at the left, the
/// one that goes ahead at the right, not stretched across the card.
class ButtonRow extends StatelessWidget {
  const ButtonRow({super.key, required this.left, required this.right, this.leftFlex = 1, this.leftFlexes, this.rightFlex = 1});
  final List<Widget> left;
  final Widget right;
  final int leftFlex;

  /// A flex for each of [left], when they are not equal (the narrow card sizes them by their labels).
  final List<int>? leftFlexes;
  final int rightFlex;

  /// Wider than this a card is not a phone's.
  static const wide = 480.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final spread = box.maxWidth <= wide;
        return Row(children: [
          for (final (i, b) in left.indexed) ...[
            if (spread) Expanded(flex: leftFlexes != null && i < leftFlexes!.length ? leftFlexes![i] : leftFlex, child: b) else SizedBox(width: 140, child: b),
            const SizedBox(width: 8),
          ],
          if (spread) Expanded(flex: rightFlex, child: right) else ...[const Spacer(), SizedBox(width: 160, child: right)],
        ]);
      });
}

/// The ⋯ at the end of the answer row: opens the app's menu of the ways around the answer. The menu is for the ask it was opened
/// on: it closes (answering nothing) when [askKey] changes or the bar goes, and a row tapped after that ask changed does nothing.
class _MoreMenu extends StatefulWidget {
  const _MoreMenu({required this.rows, required this.askKey, required this.side});
  final List<ActionRow> rows;
  final Object? askKey;
  final double side;
  @override
  State<_MoreMenu> createState() => _MoreMenuState();
}

class _Bell extends ChangeNotifier {
  void ring() => notifyListeners();
}

class _MoreMenuState extends State<_MoreMenu> {
  final _bell = _Bell();

  @override
  void didUpdateWidget(_MoreMenu old) {
    super.didUpdateWidget(old);
    if (old.askKey != widget.askKey) _bell.ring();
  }

  @override
  void dispose() {
    _bell.ring();
    _bell.dispose();
    super.dispose();
  }

  void _open() {
    final openedOn = widget.askKey;
    showActionRows(
      context,
      null,
      (
        items: [
          for (final (icon, label, hint, run) in widget.rows)
            (icon, label, hint, run == null ? null : () {
              if (mounted && widget.askKey == openedOn) run();
            }),
        ],
        danger: const [],
      ),
      closeWhen: _bell,
    );
  }

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: 'More ways to answer',
        onPressed: _open,
        // With a mouse the box is the drawn 32 (it pads out to 48 only for a finger), so it takes no more of a narrow card.
        style: IconButton.styleFrom(
            minimumSize: Size(widget.side, widget.side),
            tapTargetSize: widget.side < 48 ? MaterialTapTargetSize.shrinkWrap : MaterialTapTargetSize.padded),
        icon: const Icon(Icons.more_horiz, size: 20),
      );
}
