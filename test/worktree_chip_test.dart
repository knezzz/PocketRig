import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/desktop_shell.dart' show AppShell;
import 'package:pocket_rig/ui/rigs_home.dart';

import 'golden/fixtures.dart';

void main() {
  testWidgets('on a phone a rig name is never cut for its chip: adversarial-review shows whole', (tester) async {
    final store = await installFakes();
    AppShell.debugStartOnTeams = true;
    await tester.pumpWidget(MaterialApp(home: phone(store, const RigsHome())));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final name = find.text('adversarial-review');
    await tester.scrollUntilVisible(name, 200, scrollable: find.byType(Scrollable).first);
    expect(name, findsOneWidget);
    expect(tester.renderObject<RenderParagraph>(name).didExceedMaxLines, isFalse, reason: 'not ellipsized');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
