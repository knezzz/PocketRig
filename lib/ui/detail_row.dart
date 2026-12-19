import 'package:flutter/material.dart';

import 'kit.dart' show Chevron;
import 'theme.dart';

/// One row of a detail card: a muted label in a fixed column, then its value; or with no value, an action row (an optional
/// leading icon and the label). A tappable row is one InkWell across the card's full width, 48 tall at least, with a ›
/// ([external]: ↗, it leaves the app) in a fixed column at its end; the others are 40. The seat sheet, the details card and
/// the loose agent's page all show their facts with this.
class DetailRow extends StatelessWidget {
  const DetailRow(this.label, this.value,
      {super.key, this.onTap, this.external = false, this.icon, this.padding = const EdgeInsets.fromLTRB(14, 6, 6, 6), this.stacked = false, this.divider = false});
  final String label;
  final Widget? value;

  /// An action row's leading icon: 20 dp muted, 12 dp gap, like the app's other card action rows.
  final IconData? icon;
  final VoidCallback? onTap;
  final bool external;
  final EdgeInsets padding;

  /// The label above its value, for a narrow column (the dock's Details card).
  final bool stacked;

  /// A 1 px line under the row (the Details card's rows).
  final bool divider;

  /// The label column.
  static const labelWidth = 104.0;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    // Centred in its height: a ConstrainedBox alone would leave the content at the top of a 40 or 48 dp row. The Align takes
    // its content's height (heightFactor 1), so the minimum is what grows it, and never more.
    final row = ConstrainedBox(
      constraints: BoxConstraints(minHeight: onTap == null ? 40 : 48),
      child: Align(
        alignment: Alignment.centerLeft,
        heightFactor: 1,
        child: Padding(
        padding: padding,
        child: stacked && value != null
            ? Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text(label, style: metaText(context, color: k.muted)),
                    const SizedBox(height: 2),
                    value!,
                  ]),
                ),
                if (onTap != null) ...[const SizedBox(width: 8), const Chevron()],
              ])
            : Row(crossAxisAlignment: value == null ? CrossAxisAlignment.center : CrossAxisAlignment.start, children: [
          if (icon != null) ...[Icon(icon, size: 20, color: k.muted), const SizedBox(width: 12)],
          if (value == null)
            Expanded(child: Text(label, style: TextStyle(fontSize: kText)))
          else ...[
            SizedBox(width: labelWidth, child: Text(label, style: TextStyle(fontSize: kText, color: k.muted))),
            Expanded(child: value!),
          ],
          SizedBox(
            width: 28,
            child: onTap == null
                ? null
                : external
                    ? Icon(Icons.north_east, size: 16, color: k.faint)
                    : const Chevron(),
          ),
        ]),
        ),
      ),
    );
    final shown = divider ? DecoratedBox(decoration: BoxDecoration(border: Border(bottom: BorderSide(color: k.divider))), child: row) : row;
    return onTap == null ? shown : InkWell(onTap: onTap, child: shown);
  }
}
