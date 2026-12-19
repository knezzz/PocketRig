import 'package:flutter/material.dart';

/// A label that turns bold when [bold] without changing its width: it is as wide as its bold form. With a proportional font a bold
/// label is wider than a regular one, so a selected tab or segment would push its neighbours.
class SteadyText extends StatelessWidget {
  const SteadyText(this.text, {super.key, required this.style, required this.bold});
  final String text;

  /// The style without its weight: regular, or [FontWeight.w600] when [bold].
  final TextStyle style;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final boldWidth = (TextPainter(
            text: TextSpan(text: text, style: DefaultTextStyle.of(context).style.merge(style.copyWith(fontWeight: FontWeight.w600))),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 1)
          ..layout())
        .width;
    return SizedBox(
      width: boldWidth.ceilToDouble(),
      child: Text(text, maxLines: 1, textAlign: TextAlign.center, style: style.copyWith(fontWeight: bold ? FontWeight.w600 : FontWeight.w400)),
    );
  }
}
