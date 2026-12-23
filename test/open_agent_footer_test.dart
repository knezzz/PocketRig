import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/ui/permission_card.dart';
import 'package:pocket_rig/ui/theme.dart';

void main() {
  Future<double> heightOf(WidgetTester tester, {required bool alone}) async {
    await tester.pumpWidget(MaterialApp(theme: ThemeData(extensions: const [Tokens.dark]), home: Scaffold(body: Center(child: OpenAgent(alone: alone, onPressed: () {})))));
    return tester.getSize(find.byType(OpenAgent)).height;
  }

  testWidgets('a card whose only footer is Open agent has no blank band under it; beside a button it keeps its tall box', (tester) async {
    expect(await heightOf(tester, alone: false), 48, reason: 'a finger: 14 + 2 x 17');
    expect(await heightOf(tester, alone: true), 48, reason: 'a finger keeps the whole box');
    // A tap 20 px below the link's centre still opens it (the 17 px slop below the 15 px text line, inside the box).
    var opened = 0;
    await tester.pumpWidget(MaterialApp(theme: ThemeData(extensions: const [Tokens.dark]), home: Scaffold(body: Center(child: OpenAgent(alone: true, onPressed: () => opened++)))));
    await tester.tapAt(tester.getCenter(find.text('Open agent')) + const Offset(0, 20));
    expect(opened, 1, reason: '20 px below the centre, on touch');
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    expect(await heightOf(tester, alone: false), 32);
    expect(await heightOf(tester, alone: true), 18, reason: 'a mouse: the link and a few px');
  });
}
