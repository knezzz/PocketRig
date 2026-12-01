import 'package:flutter/material.dart';

import 'theme.dart';

/// The app's text link: 12dp, underlined, ink and semibold, or [quiet] (muted, medium) for the one that is not the way on.
/// The compact 32dp size (its tap area pads out to 48). Used for "Terminal", "Open in chat ›", "Show all" and the like.
class LinkButton extends StatelessWidget {
  const LinkButton(this.label, {super.key, required this.onPressed, this.quiet = false});
  final String label;
  final VoidCallback? onPressed;
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        foregroundColor: quiet ? k.muted : k.ink,
        textStyle: TextStyle(
            fontFamily: fontSans, fontSize: 12, fontWeight: quiet ? FontWeight.w500 : FontWeight.w600, decoration: TextDecoration.underline),
      ).merge(compactAction),
      child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }
}
