import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/data/host_store.dart';
import 'package:pocket_rig/terminal/transport.dart' show debugOpenTerminal;
import 'package:pocket_rig/ui/tiles_screen.dart';

import 'golden/fixtures.dart';

void main() {
  testWidgets('a tile of a seat at its usage limit shows "at usage limit · resets Nh" whole, in the three-column Mac grid', (tester) async {
    final store = await installFakes();
    isDesktop = true;
    showUsageLimit = true;
    addTearDown(() {
      isDesktop = false;
      showUsageLimit = false;
    });
    debugOpenTerminal = (h, t) async => FakeTerminal('t');
    await fleet.feedFor(homelab).refresh();
    final withSeats = fleet.feedFor(homelab).rigs.firstWhere((r) => r.rig.name == 'conveyor');
    final rig = withSeats.rig;
    final seats = withSeats.seats;
    for (final w in [720.0, 800.0, 1000.0]) {
      await tester.binding.setSurfaceSize(Size(w, 800));
      await tester.pumpWidget(MaterialApp(home: phone(store, TilesScreen(rig: rig, seats: seats, projectName: 'app'), width: w)));
      await tester.pump(const Duration(milliseconds: 300));
      final limit = find.textContaining('at usage limit');
      expect(limit, findsWidgets);
      for (final e in limit.evaluate()) {
        final p = e.renderObject as RenderParagraph;
        expect(p.didExceedMaxLines, isFalse, reason: 'cut at $w px: ${(e.widget as Text).data}');
      }
    }
    await tester.binding.setSurfaceSize(null);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
