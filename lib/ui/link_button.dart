import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'kit.dart' show navMouse;
import 'theme.dart';

/// The app's text link: 12dp, underlined, ink and semibold, or [quiet] (muted, medium) for the one that is not the way on.
/// It is laid out as its text, with no side padding, so it sits on the edge it aligns to and a section header with a link is no
/// taller than one without; its tap area reaches [tapSlop] above and below the text: 48dp in all on touch, 32 with a mouse. The
/// row around it has to be that tall for the whole area to count (a 32dp section label row gives 32 on touch). Used for
/// "Terminal", "Show all", "Deny & tell it instead…" and the like.
class LinkButton extends StatelessWidget {
  const LinkButton(this.label, {super.key, required this.onPressed, this.quiet = false});
  final String label;
  final VoidCallback? onPressed;
  final bool quiet;

  /// How far the tap area reaches past the text (a 15dp line), up and down: to 48dp in all on touch, to 32 with a mouse.
  static double tapSlop() => navMouse() ? 9 : 17;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return TapSlop(
      top: tapSlop(),
      bottom: tapSlop(),
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          padding: EdgeInsets.zero,
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
          foregroundColor: quiet ? k.muted : k.ink,
          textStyle: TextStyle(
              fontFamily: fontSans, fontSize: 12, fontWeight: quiet ? FontWeight.w500 : FontWeight.w600, decoration: TextDecoration.underline),
        ),
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
  }
}

/// Takes taps up to [top] above and [bottom] below its child and hands them to it, without making the child any taller in layout.
/// (Only where the parent passes the tap on: a row's own bounds still bound it, but a child that is no taller than its slot still
/// gets what lies above and below it in the parent.)
class TapSlop extends SingleChildRenderObjectWidget {
  const TapSlop({super.key, this.top = 0, this.bottom = 0, required super.child});
  final double top, bottom;
  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTapSlop(top, bottom);
  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) {
    (renderObject as _RenderTapSlop)
      ..top = top
      ..bottom = bottom;
  }
}

class _RenderTapSlop extends RenderProxyBox {
  _RenderTapSlop(this.top, this.bottom);
  double top, bottom;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (position.dx < 0 || position.dx >= size.width || position.dy < -top || position.dy >= size.height + bottom) return false;
    final inside = Offset(position.dx, position.dy.clamp(0, size.height - 0.01));
    if (child?.hitTest(result, position: inside) ?? false) {
      result.add(BoxHitTestEntry(this, position));
      return true;
    }
    return false;
  }
}
