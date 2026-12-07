import 'package:flutter/material.dart';

import 'theme.dart';

/// The one thin bar above a chat's messages: the git line and a tool-call group's "N tool calls" fold share its height,
/// fill and padding. A null [onTap] makes it a plain strip.
class InfoBar extends StatelessWidget {
  const InfoBar({super.key, required this.child, this.onTap, this.trailing, this.dense = false, this.color});
  final Widget child;
  final VoidCallback? onTap;
  final Widget? trailing;

  /// The Mac chat's tight row: 8 x 4 padding, no minimum height beyond its text.
  final bool dense;

  /// The background (the header fill by default).
  final Color? color;

  static const height = 40.0;

  @override
  Widget build(BuildContext context) => Material(
        color: color ?? Tokens.of(context).headerFill,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: dense ? 0 : height),
            child: Padding(
              padding: dense ? const EdgeInsets.symmetric(horizontal: 8, vertical: 4) : const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(children: [
                Expanded(child: child),
                if (trailing != null) ...[const SizedBox(width: 8), trailing!],
              ]),
            ),
          ),
        ),
      );
}
