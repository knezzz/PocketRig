import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/kit.dart' show SectionLabel;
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

  testWidgets('a section header row is 32 to tap (24 in layout, drawn 8 up into the gap above), with a link or not', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        home: Scaffold(
            body: Padding(
                padding: const EdgeInsets.only(top: 40),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const SizedBox(height: 20), // what lies above a header (the gap the 8 is drawn up into)
                  SectionLabel('Queue', trailing: LinkButton('Show all', onPressed: () => taps++)),
                  const SectionLabel('Activity'),
                ])))));
    final first = tester.getRect(find.byType(SectionLabel).first);
    final last = tester.getRect(find.byType(SectionLabel).last);
    expect(first.height, SectionLabel.minHeight - SectionLabel.pull, reason: 'the gap above is what it was');
    expect(last.height, first.height, reason: 'the same height with or without a link');
    final x = tester.getCenter(find.byType(LinkButton)).dx;
    await tester.tapAt(Offset(x, first.top - 7)); // the 8 drawn up into the gap above
    await tester.tapAt(Offset(x, first.bottom - 1));
    await tester.tapAt(Offset(x, first.center.dy));
    expect(taps, 3, reason: 'the link\'s hit box is the 32dp row');
    await tester.tapAt(Offset(x, first.top - 12));
    expect(taps, 3, reason: 'above the row it is not the link\'s');
  });
}
