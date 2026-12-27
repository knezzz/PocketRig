import 'package:flutter/material.dart';

import 'theme.dart';

/// One row of a settings group (Settings, Computers, a team's Details): a title, an optional line under it, and at the right a value
/// or a control (a switch, a button). A tappable row opens something; one with a [trailing] control leaves the tap to it.
class SettingRow extends StatelessWidget {
  const SettingRow(this.title, {super.key, this.sub, this.value, this.monoValue = false, this.trailing, this.onTap});
  final String title;
  final String? sub;

  /// Plain text at the right (a computer's name, a folder: [monoValue]).
  final String? value;
  final bool monoValue;

  /// A control at the right (a switch, a button), after the [value] when there is one.
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final row = LayoutBuilder(builder: (context, box) => ConstrainedBox(
      constraints: BoxConstraints(minHeight: sub == null ? 56 : 60),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(title, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w500, color: k.ink)),
              if (sub != null) Text(sub!, style: TextStyle(fontSize: kSmall, color: k.muted)),
            ]),
          ),
          if (value != null) ...[
            const SizedBox(width: 12),
            // The title keeps at least 45% of the row; the value takes what it needs of the rest, at the right.
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: box.maxWidth * 0.55),
              child: Text(value!,
                  textAlign: TextAlign.end,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: (monoValue ? mono(context, size: kText) : const TextStyle()).copyWith(fontSize: kText, color: k.ink)),
            ),
          ],
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
        ]),
      ),
    ));
    return onTap == null ? row : InkWell(onTap: onTap, child: row);
  }

}
