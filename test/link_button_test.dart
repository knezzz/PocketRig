import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/link_button.dart';
import 'package:pocket_rig/ui/theme.dart';

void main() {
  testWidgets('a link is laid out as its text (no side padding, no extra height) and is tapped 16dp above and below it on touch',
      (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        home: Scaffold(
            body: Align(
                alignment: Alignment.topLeft,
                child: Padding(
                    padding: const EdgeInsets.only(left: 20, top: 40),
                    child: SizedBox(height: 60, child: Align(alignment: Alignment.centerLeft, child: LinkButton('Show all', onPressed: () => taps++))))))));
    final r = tester.getRect(find.byType(LinkButton));
    expect(r.height, lessThan(24), reason: 'text height, not a 32 or 48 box');
    expect(r.left, 20, reason: 'the text sits on the edge it aligns to');
    final c = r.center;
    await tester.tapAt(Offset(c.dx, r.top - 14)); // touch: the area reaches 16dp past the text
    await tester.tapAt(Offset(c.dx, r.bottom + 14));
    await tester.tapAt(c);
    expect(taps, 3, reason: '48dp to tap on touch');
    await tester.tapAt(Offset(c.dx, r.top - 18));
    expect(taps, 3, reason: 'past the slop it is not the link\'s');
  });
}
