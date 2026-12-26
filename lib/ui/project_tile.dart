import 'package:flutter/material.dart';

import '../data/project_icons.dart';
import '../models.dart' show Host;
import 'host_color.dart' show hostPalette;
import 'kit.dart' show goneColor;
import 'theme.dart';

/// A project's mark: the app icon found in its folder when [host] and [path] are given and one was found, else its first letter,
/// white, on a rounded square whose colour comes from its name (the same project is the same colour on every screen). Both
/// fill the same rounded square. [gone] (a folder with nothing running) greys it.
class ProjectTile extends StatelessWidget {
  const ProjectTile(this.name, {super.key, this.size = 20, this.gone = false, this.host, this.path});
  final String name;
  final double size;
  final bool gone;
  final Host? host;
  final String? path;

  static Color colorOf(String name) => hostPalette[name.codeUnits.fold(0, (a, c) => a + c) % hostPalette.length];

  @override
  Widget build(BuildContext context) {
    final h = host, p = path;
    if (h == null || p == null) return _letter(context);
    return ListenableBuilder(
      listenable: projectIcons,
      builder: (context, _) {
        final icon = projectIcons.of(h, p);
        return icon == null ? _letter(context) : _icon(context, icon);
      },
    );
  }

  Widget _icon(BuildContext context, ProjectIcon icon) {
    final k = Tokens.of(context);
    final scale = 1 / icon.side;
    final px = (size * scale * MediaQuery.devicePixelRatioOf(context)).ceil();
    // Just the picture, filling the tile: the image is drawn [scale] times as big and moved so its picture is centred.
    Widget img = Transform(
      alignment: Alignment.center,
      transform: Matrix4.translationValues(-((icon.l + icon.side / 2) - 0.5) * size * scale, -((icon.t + icon.side / 2) - 0.5) * size * scale, 0)
        ..scaleByDouble(scale, scale, 1, 1),
      child: Image.memory(icon.bytes,
          width: size, height: size, fit: BoxFit.contain, cacheWidth: px, filterQuality: FilterQuality.medium, gaplessPlayback: true,
          errorBuilder: (c, e, st) => _letter(context)),
    );
    // Greyed like the letter tile: no colour, faded.
    if (gone) {
      img = Opacity(
        opacity: 0.5,
        child: ColorFiltered(
          colorFilter: const ColorFilter.matrix([0.2126, 0.7152, 0.0722, 0, 0, 0.2126, 0.7152, 0.0722, 0, 0, 0.2126, 0.7152, 0.0722, 0, 0, 0, 0, 0, 1, 0]),
          child: img,
        ),
      );
    }
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        clipBehavior: Clip.antiAlias,
        // The tile's own rounded square. A see-through picture sits on a neutral fill (exactly the tile); a solid one has none.
        decoration: BoxDecoration(color: icon.plate ? k.fill : null, borderRadius: BorderRadius.circular(size / 4)),
        child: img,
      ),
    );
  }

  Widget _letter(BuildContext context) {
    final letter = name.isEmpty ? '?' : name.characters.first.toUpperCase();
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: gone ? goneColor(Tokens.of(context)) : colorOf(name), borderRadius: BorderRadius.circular(size / 4)),
        child: Text(letter, style: TextStyle(color: Colors.white, fontSize: size * 0.55, fontWeight: FontWeight.w600, height: 1)),
      ),
    );
  }
}
