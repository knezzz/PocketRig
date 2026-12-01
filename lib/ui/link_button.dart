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
    return _TapSlop(
      slop: tapSlop(),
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

/// Takes taps up to [slop] above and below its child and hands them to it, without making the child any taller in layout.
class _TapSlop extends SingleChildRenderObjectWidget {
  const _TapSlop({required this.slop, required super.child});
  final double slop;
  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTapSlop(slop);
  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) => (renderObject as _RenderTapSlop).slop = slop;
}

class _RenderTapSlop extends RenderProxyBox {
  _RenderTapSlop(this.slop);
  double slop;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (position.dx < 0 || position.dx >= size.width || position.dy < -slop || position.dy >= size.height + slop) return false;
    final inside = Offset(position.dx, position.dy.clamp(0, size.height - 0.01));
    if (child?.hitTest(result, position: inside) ?? false) {
      result.add(BoxHitTestEntry(this, position));
      return true;
    }
    return false;
  }
}
