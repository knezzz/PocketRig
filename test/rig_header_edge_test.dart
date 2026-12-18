import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/ui/rig_screen.dart';

import 'golden/fixtures.dart';

void main() {
  for (final w in [390.0, 320.0]) {
    testWidgets('phone rig page at $w: the back arrow, the first tab and the cards share one left edge', (tester) async {
      final store = await installFakes();
      tester.view.physicalSize = Size(w, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await fleet.feedFor(homelab).refresh();
      final rig = fleet.feedFor(homelab).rigs.map((r) => r.rig).firstWhere((r) => r.name == 'conveyor');
      await tester.pumpWidget(MaterialApp(home: phone(store, RigScreen(rig: rig, projectName: 'app'))));
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final back = tester.getRect(find.byIcon(Icons.chevron_left).first).left + 8; // the ink starts 8 in, the icon is drawn 8 left
      expect(back, tester.getRect(find.text('Agents').first).left, reason: 'arrow glyph and first tab');
      expect(tester.getRect(find.byTooltip('Back')).width, greaterThanOrEqualTo(44), reason: 'the tap box is kept');
      final card = tester.widgetList<Material>(find.byType(Material)).map((m) => tester.getRect(find.byWidget(m))).firstWhere((r) => r.top > 230 && r.width < w);
      expect(card.left, back, reason: 'the first card');
    });
  }
}
