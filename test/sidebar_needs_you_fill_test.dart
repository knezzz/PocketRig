import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart';

import 'desktop_test.dart' show pumpDesktop;
import 'golden/fixtures.dart';

void main() {
  testWidgets('sidebar: no agent row has a needs-you tint (its icons say it)', (tester) async {
    final store = await installFakes();
    fleet.toggleRig('r:${homelab.id}|r-conveyor', allShown: false);
    await pumpDesktop(tester, store);
    for (var i = 0; i < 5 && find.text('lead').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final sidebar = find.descendant(of: find.byKey(const ValueKey('sidebar')), matching: find.byType(ListView));
    Finder rowOf(String name) => find.ancestor(of: find.descendant(of: sidebar, matching: find.text(name)).first, matching: find.byType(Material)).first;
    // The canvas: no tint on an agent row, whatever its state; its icon, name and status icon already say it.
    expect(tester.widget<Material>(rowOf('lead')).color, Colors.transparent, reason: 'lead waits on you: still no fill');
    expect(tester.widget<Material>(rowOf('impl')).color, Colors.transparent, reason: 'a normal row has no fill');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
