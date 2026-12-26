import 'package:flutter/material.dart';

import '../models.dart';
import 'theme.dart';

/// The one identity palette, for projects (ProjectTile) and computers (dots, names, the colour picker): none in a status hue (no
/// green, amber, red or accent blue), each white-on-it at 4.5:1 or more, the same in light and dark. The last is grey, for "no colour".
const hostPalette = <Color>[
  Color(0xFF7254B5), // violet
  Color(0xFFA24A78), // plum
  Color(0xFF876249), // brown
  Color(0xFF566B7F), // slate
  Color(0xFF5160B5), // indigo
  Color(0xFF8E5A9B), // mauve
  Color(0xFF8A6D3B), // bronze
  Color(0xFF5B5F6B), // ink
];

/// The colours the app saved before the palette was one list (computers' eight, projects' six): each reads as the palette colour nearest
/// its hue. A colour picked by hand is not in this list and stays as picked.
const _retired = <int>{
  0xFF8E44AD, 0xFFC2185B, 0xFF00897B, 0xFF3949AB, 0xFF8D6E63, 0xFF0097A7, 0xFF7C8A1E, 0xFF546E7A,
  0xFF4A63B8, 0xFF167A6F, 0xFF4A3F7A, 0xFF9A4A2E, 0xFF2E6F8E, 0xFF7A4A7A,
};

/// The palette colour whose hue is nearest [c]'s.
Color nearestInPalette(Color c) {
  double gap(Color p) {
    final d = (HSLColor.fromColor(p).hue - HSLColor.fromColor(c).hue).abs();
    return d > 180 ? 360 - d : d;
  }
  return (hostPalette.toList()..sort((a, b) => gap(a).compareTo(gap(b)))).first;
}

/// [host]'s color: the one picked in its settings, else one fixed by its id, so two hosts differ without setup.
/// With [k], a square or dot drawn on its ground is lifted to 3:1 (the saved value stays); without, the raw colour.
Color hostColor(Host host, [Tokens? k]) {
  final saved = host.color == null ? null : (_retired.contains(host.color) ? nearestInPalette(Color(host.color!)) : Color(host.color!));
  final c = saved ?? hostPalette[host.id.codeUnits.fold(0, (a, b) => a + b) % hostPalette.length];
  return k == null ? c : readableOn(c, k.ground, minContrast: 3);
}

/// WCAG contrast of [a] over [b].
double contrastRatio(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (x > y ? x + .05 : y + .05) / (x > y ? y + .05 : x + .05);
}

/// [c] as text on [ground]: when it is too close to the ground to read, its lightness moves (up on a dark ground, down on
/// a light one) until it reaches [minContrast]; hue and saturation stay, so it is still the colour that was picked.
Color readableOn(Color c, Color ground, {double minContrast = 4.5}) {
  if (contrastRatio(c, ground) >= minContrast) return c;
  final hsl = HSLColor.fromColor(c);
  final up = ground.computeLuminance() < .5;
  var l = hsl.lightness;
  while (contrastRatio(hsl.withLightness(l).toColor(), ground) < minContrast && (up ? l < 1 : l > 0)) {
    l = (up ? l + .01 : l - .01).clamp(0.0, 1.0);
  }
  return hsl.withLightness(l).toColor();
}

/// The color [host]'s name is drawn in on [k]'s ground: its own, pulled toward readable when it is not.
Color hostTextColor(Host host, Tokens k) => readableOn(hostColor(host), k.ground);

/// [host]'s name in its color, for a header's overline, with [rest] after it (" · project") in [style].
Widget hostOverline(Host host, TextStyle? style, {String? rest, int maxLines = 1}) => Builder(
      builder: (context) => Text.rich(
        TextSpan(style: style, children: [
          TextSpan(text: host.name, style: TextStyle(color: hostTextColor(host, Tokens.of(context)), fontWeight: FontWeight.w600)),
          if (rest != null) TextSpan(text: ' · $rest'),
        ]),
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
      ),
    );
