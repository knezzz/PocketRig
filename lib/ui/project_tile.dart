import 'package:flutter/material.dart';

import 'kit.dart' show goneColor;
import 'theme.dart';

/// A project's mark: its first letter, white, on a rounded square whose colour comes from its name (the same project is the same
/// colour on every screen). [gone] (a folder with nothing running) greys it.
class ProjectTile extends StatelessWidget {
  const ProjectTile(this.name, {super.key, this.size = 20, this.gone = false});
  final String name;
  final double size;
  final bool gone;

  static const _palette = [Color(0xFF4A63B8), Color(0xFF167A6F), Color(0xFF4A3F7A), Color(0xFF9A4A2E), Color(0xFF2E6F8E), Color(0xFF7A4A7A)];

  static Color colorOf(String name) => _palette[name.codeUnits.fold(0, (a, c) => a + c) % _palette.length];

  @override
  Widget build(BuildContext context) {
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
