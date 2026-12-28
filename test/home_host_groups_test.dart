import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart';
import 'package:pocket_rig/ui/desktop_shell.dart' show AppShell, HostHeaderRow;
import 'package:pocket_rig/ui/home_body.dart' show PhoneProjectCard;
import 'package:pocket_rig/ui/kit.dart' show NeedsBadge;
import 'package:pocket_rig/ui/rigs_home.dart';

import 'golden/fixtures.dart';

void main() {
  testWidgets('the phone Home groups its projects under each computer\'s header; one tap folds it, kept across launches, and a folded one keeps its needs-you count', (tester) async {
    final store = await installFakes();
    tester.view.physicalSize = const Size(390, 4000); // tall: the list builds every computer's group
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppShell.debugStartOnTeams = true;
    await tester.pumpWidget(MaterialApp(home: phone(store, const RigsHome(), height: 4000, exact: true)));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final headers = find.byType(HostHeaderRow);
    expect(headers, findsNWidgets(store.hosts.length));
    expect(find.descendant(of: headers.first, matching: find.text(store.hosts.first.name)), findsOneWidget);
    final cards = find.byType(PhoneProjectCard);
    final open = tester.widgetList(cards).length;
    expect(open, greaterThan(0));
    expect(find.descendant(of: headers.first, matching: find.byType(NeedsBadge)), findsNothing, reason: 'open: the projects show it');

    await tester.tap(find.descendant(of: headers.first, matching: find.text(store.hosts.first.name)));
    await tester.pump();
    await tester.pump();
    expect(store.hostFolds, contains(store.hosts.first.id));
    expect(tester.widgetList(cards).length, lessThan(open), reason: 'its projects are folded away');
    expect(find.descendant(of: headers.first, matching: find.byType(NeedsBadge)), findsOneWidget, reason: 'the header keeps what needs you');

    final one = find.bySemanticsLabel(RegExp('^(Open|Fold) ${store.hosts.first.name}'));
    expect(one, findsOneWidget, reason: 'the row and its chevron are one control to a screen reader');
    expect(find.bySemanticsLabel(RegExp('^${store.hosts.first.name}\\b')), findsNothing);

    final again = HostStore();
    await tester.runAsync(again.load);
    expect(again.hostFolds, contains(store.hosts.first.id), reason: 'kept across launches, as the sidebar keeps it');

    await tester.tap(find.descendant(of: headers.first, matching: find.text(store.hosts.first.name)));
    await tester.pump();
    await tester.pump();
    expect(tester.widgetList(cards).length, open);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
  });
}
