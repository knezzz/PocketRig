import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/ui/project_screen.dart';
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
      expect(tester.getRect(find.text('app').first).left, back, reason: 'the meta line under the title');
      final firstLine = tester.getRect(find.text('app').first).top;
      for (final t in ['PR #42', 'feat/409-retry']) {
        final r = tester.getRect(find.textContaining(t).first);
        if (r.top > firstLine + 10) {
          expect(tester.getRect(find.ancestor(of: find.textContaining(t).first, matching: find.byType(InkWell)).first).left, back, reason: '$t wrapped: it starts where the first line does');
        }
      }
      expect(tester.getRect(find.byIcon(Icons.more_horiz).first).right - 4, w - 20, reason: 'the ⋯ ink on the right margin');
      expect(card.right, w - 20, reason: 'the first card, right edge');
    });
    testWidgets('the Work tab at $w: the switcher, filters, board tabs and cards start on the same edge as the header', (tester) async {
      final store = await installFakes();
      tester.view.physicalSize = Size(w, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await fleet.feedFor(homelab).refresh();
      final rig = fleet.feedFor(homelab).rigs.map((r) => r.rig).firstWhere((r) => r.name == 'conveyor');
      await tester.pumpWidget(MaterialApp(home: phone(store, RigScreen(rig: rig, projectName: 'app', tab: 1))));
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final edge = tester.getRect(find.text('Agents').first).left;
      double left(Finder f) => tester.getRect(f.first).left;
      expect(left(find.byWidgetPredicate((w) => w.runtimeType.toString().startsWith('Segmented<'))), edge, reason: 'the Board | Handoffs switcher');
      expect(left(find.ancestor(of: find.text('Everyone'), matching: find.byType(InkWell))), edge, reason: 'the filters');
      expect(left(find.text('To do 2')), edge, reason: 'the board tabs');
      final add = tester.getRect(find.text('Add').first), every = tester.getRect(find.text('Everyone').first);
      expect((add.center.dy - every.center.dy).abs(), lessThan(8), reason: 'Add on the first line, beside Everyone');
      expect(tester.takeException(), isNull, reason: 'no overflow at $w');
      expect(tester.getRect(find.ancestor(of: find.text('Slice 3 — retry 409s'), matching: find.byType(InkWell)).first).right, w - 20, reason: 'the card, right edge');
      expect(left(find.ancestor(of: find.text('Slice 3 — retry 409s'), matching: find.byType(InkWell))), edge, reason: 'the card');
    });
    testWidgets('the project page at $w: the meta line and the ⋯ on the 20 margins', (tester) async {
      final store = await installFakes();
      tester.view.physicalSize = Size(w, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: phone(store, const ProjectScreen(path: app))));
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.getRect(find.textContaining('~/code/app').first).left, 20, reason: 'the meta line');
      expect(tester.getRect(find.byIcon(Icons.more_horiz).first).right - 4, w - 20, reason: 'the ⋯ ink');
    });
  }
}
