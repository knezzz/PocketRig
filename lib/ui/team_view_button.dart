import 'package:flutter/material.dart';

import '../data/fleet.dart' show RigView;
import 'theme.dart';

/// What a screen reader (and the tooltip) hears for a row's chevron: its name and which children show.
String viewLabel(String name, RigView v) => switch (v) {
      RigView.collapsed => '$name collapsed',
      RigView.active => '$name showing active agents',
      RigView.all => '$name showing all agents',
    };

/// The same for a team's view button, whose collapsed view still lists the main agent.
String teamViewLabel(String name, RigView v) => switch (v) {
      RigView.collapsed => '$name showing the main agent only',
      RigView.active => '$name showing working and watched agents',
      RigView.all => '$name showing all agents',
    };

/// The one button that sets what a team lists under its row, on the phone's rows and the Mac sidebar: three bars, as many filled as
/// the view (1 the main agent only, 2 the main agent and whoever works or needs you, 3 every agent). A tap goes to the next view.
/// [size] is its square: 44 for a finger, 36 in the sidebar. [hairline] draws the line that parts it from the row it sits in.
class TeamViewButton extends StatelessWidget {
  const TeamViewButton({super.key, required this.name, required this.view, required this.onTap, this.size = 44, this.height, this.hairline = false});
  final String name;
  final RigView view;
  final VoidCallback onTap;
  final double size;

  /// Its height when that differs from [size] (the sidebar's 36-wide button sits in a row not taller than its name line).
  final double? height;
  final bool hairline;

  static int filled(RigView v) => switch (v) { RigView.collapsed => 1, RigView.active => 2, RigView.all => 3 };

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final label = teamViewLabel(name, view);
    final n = filled(view);
    return Semantics(
      button: true,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: size,
            height: height ?? size,
            child: DecoratedBox(
              decoration: BoxDecoration(border: hairline ? Border(left: BorderSide(color: k.divider)) : null),
              child: Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  for (var i = 0; i < 3; i++) ...[
                    if (i > 0) const SizedBox(height: 3),
                    Container(
                      width: 16,
                      height: 2,
                      decoration: BoxDecoration(color: i < n ? k.ink : k.muted.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(1)),
                    ),
                  ],
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
