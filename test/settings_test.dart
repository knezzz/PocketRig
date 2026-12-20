import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart';
import 'package:pocket_rig/ui/agent_view_switch.dart' show AgentView;
import 'package:pocket_rig/ui/appearance.dart';
import 'package:pocket_rig/ui/open_agents_on.dart';
import 'package:pocket_rig/ui/debug_overlay_setting.dart';
import 'package:pocket_rig/ui/hosts_screen.dart';
import 'package:pocket_rig/ui/computers_screen.dart';import 'package:pocket_rig/ui/theme.dart';
import 'package:pocket_rig/ui/usage_screen.dart' show UsageScreen;

import 'golden/fixtures.dart';

Finder get _page => find.byType(Scrollable).first;

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUp(() => animateStatusSpinners = false);
  tearDown(() => hostLastSeen.clear());

  testWidgets('Computers, wide: the list and the selected host\'s editor sit side by side; the editor\'s switch turns a host off', (tester) async {
    final store = await installFakes();
    HostEditor.checkOnOpen = false;
    addTearDown(() => HostEditor.checkOnOpen = true);
    addTearDown(() => macbook.enabled = true); // the fixture host is shared between tests
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: phone(store, const ComputersScreen(), root: true)));
    await _settle(tester);
    expect(tester.widget<HostEditor>(find.byType(HostEditor)).host?.id, homelab.id, reason: 'the first computer\'s editor is beside the list');
    final host = tester.getRect(find.byKey(ValueKey(homelab.id)));    expect(host.left, 20, reason: 'the host rows start on the gutter');
    expect(tester.getTopLeft(find.text('Computers')).dx, 20, reason: 'the title on the 20 gutter');
    expect(host.height, greaterThanOrEqualTo(60), reason: 'a host row is a RowTile tall');
    await tester.tap(find.descendant(of: find.byKey(ValueKey(macbook.id)), matching: find.text(macbook.name)));
    await _settle(tester);
    expect(tester.widget<HostEditor>(find.byType(HostEditor)).host?.id, macbook.id, reason: 'selected, not pushed');
    expect(find.byType(HostEditor), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(HostEditor), matching: find.byType(Switch)).first);
    await _settle(tester);
    expect(store.hosts.any((h) => h.id == macbook.id), isFalse, reason: 'off: hidden from the app, its teams with it');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Computers: + Add in a narrow pane (a wide window with the sidebar open) pushes the editor', (tester) async {
    final store = await installFakes();
    HostEditor.checkOnOpen = false;
    addTearDown(() => HostEditor.checkOnOpen = true);
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The window is wide, the pane (what the sidebar leaves) is 800.
    await tester.pumpWidget(MaterialApp(
        home: phone(store, const Row(children: [SizedBox(width: 480), Expanded(child: ComputersScreen())]), root: true)));
    await _settle(tester);
    expect(find.byType(HostEditor), findsNothing, reason: 'the narrow layout has no pane editor');
    await tester.tap(find.text('+ Add'));
    await _settle(tester);
    expect(find.byType(HostEditor), findsOneWidget, reason: 'pushed, as on a phone');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Computers: On group, each host one honest state line, a ⋯ on every row', (tester) async {
    final store = await installFakes();
    await tester.pumpWidget(MaterialApp(home: phone(store, const ComputersScreen(), root: true)));
    await _settle(tester);
    expect(find.text('On'), findsOneWidget);
    expect(find.text('Off'), findsNothing, reason: 'an empty group is hidden');
    expect(find.text('+ Add'), findsOneWidget);
    expect(find.byTooltip('More for homelab'), findsOneWidget);
    expect(tester.getSize(find.ancestor(of: find.text('+ Add'), matching: find.byType(TextButton)).first).height, greaterThanOrEqualTo(44), reason: '+ Add is a 44 high target');
    expect(tester.getSize(find.byTooltip('More for homelab')).height, greaterThanOrEqualTo(44), reason: 'so is the ⋯');
    expect(find.byTooltip('More for macbook'), findsOneWidget);
    await tester.tap(find.byTooltip('More for homelab'));
    await _settle(tester);
    expect(find.text('Rescan'), findsOneWidget);
    expect(find.text('Schedules'), findsOneWidget);
    // homelab answers: online, its running rigs, the version. macbook doesn't: offline, in red, with Retry.
    expect(find.textContaining(RegExp(r'^online · \d+ teams? · OpenRig 0\.7\.6$')), findsOneWidget);
    final offline = tester.widget<Text>(find.text('offline'));
    expect(offline.style?.color, Tokens.light.removed);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('Settings: one Computers row, App holds appearance and the debug overlay', (tester) async {
    final store = await installFakes();
    await tester.pumpWidget(MaterialApp(home: phone(store, const HostsScreen(), root: true)));
    await _settle(tester);
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('2 on'), findsOneWidget, reason: 'one row to the Computers page');
    expect(find.text('+ Add computer'), findsNothing);
    expect(find.byType(HostStateTile), findsNothing);

    await tester.scrollUntilVisible(find.text('Debug overlay'), 200, scrollable: _page);
    expect(find.text('Pinned folders'), findsNothing, reason: 'pin and unpin belong in each project');
    expect(find.text('Developer'), findsOneWidget);

    addTearDown(() => debugOverlay.value = true);
    expect(debugOverlay.value, isTrue);
    // The debug overlay's switch is the one outside the host rows (each of those has its own on/off).
    final overlay = find.byWidgetPredicate((w) => w is Switch && w.value == debugOverlay.value).last;
    await tester.ensureVisible(overlay);
    await tester.pumpAndSettle();
    await tester.tap(overlay);
    await tester.pumpAndSettle();
    expect(debugOverlay.value, isFalse);

    addTearDown(() => appearance.value = ThemeMode.dark);
    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
    expect(appearance.value, ThemeMode.light);

    addTearDown(() => openAgentsOn.value = AgentView.terminal);
    expect(find.text('Open agents on'), findsOneWidget);
    await tester.tap(find.text('Chat'));
    await tester.pumpAndSettle();
    expect(openAgentsOn.value, AgentView.chat);
  });

  testWidgets('Settings: Usage is one row that opens the Usage page with the accounts', (tester) async {
    final store = await installFakes();
    await tester.pumpWidget(MaterialApp(home: phone(store, const HostsScreen(), root: true)));
    await _settle(tester);
    final row = find.textContaining('of the 5-hour limit used');
    await tester.scrollUntilVisible(row, 200, scrollable: _page);
    await tester.tap(row);
    await _settle(tester);
    expect(find.byType(UsageScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('first run: four steps, each saying what it still needs, then the editor with what was filled in',
      (tester) async {
    await installFakes();
    FlutterSecureStorage.setMockInitialValues({});
    final store = HostStore();
    await store.load();
    HostEditor.checkOnOpen = false;
    addTearDown(() => HostEditor.checkOnOpen = true);
    await tester.binding.setSurfaceSize(const Size(390, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: phone(store, const HostsScreen(), root: true)));
    await tester.pump();

    expect(find.text('Connect your first computer'), findsOneWidget);
    expect(find.text('Enabled'), findsNothing);
    await tester.tap(find.text('It\'s on'));
    await tester.pump();

    expect(find.text('Type the computer\'s name to go on'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue')).onPressed, isNull);
    await tester.enterText(find.widgetWithText(TextField, 'Computer address'), 'mini.tail1234.ts.net');
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await tester.pump();

    expect(find.text('Type your user name on the computer to go on'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Your user on the computer'), 'me');
    await tester.pump();
    expect(find.text('Make a key to go on'), findsOneWidget);
    await tester.tap(find.text('Make a key'));
    await tester.pump();
    expect(find.textContaining('ssh-ed25519 '), findsOneWidget, reason: 'the line for authorized_keys');
    await tester.tap(find.text('Continue'));
    await tester.pump();

    await tester.tap(find.text('Continue to test and save'));
    await tester.pumpAndSettle();
    expect(find.byType(HostEditor), findsOneWidget);
    expect(find.text('mini'), findsWidgets, reason: 'named after the address');
    expect(find.text('mini.tail1234.ts.net'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('ntfy topic'), 300, scrollable: _page);
    expect(find.textContaining('pocketrig-'), findsWidgets, reason: 'notifications on: a topic was made');
    expect(store.hosts, isEmpty, reason: 'nothing saved until Save');
  });

  testWidgets('host editor: health on open, one Save, and tools that say what they need', (tester) async {
    final store = await installFakes();
    await tester.pumpWidget(MaterialApp(home: phone(store, HostEditor(host: homelab))));
    await _settle(tester);

    expect(find.text('Online · tailnet · OpenRig 0.7.6'), findsOneWidget);
    await tester.tap(find.text('Online · tailnet · OpenRig 0.7.6'));
    await tester.pump();
    expect(find.text('Save'), findsOneWidget, reason: 'one Save, in the header');
    expect(find.text('direct · :7433'), findsOneWidget);
    expect(find.text('Needs an SSH key'), findsWidgets, reason: 'homelab has no key yet');
    expect(find.text('Test again'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Restart daemon…'), 300, scrollable: _page);
    final restart = find.ancestor(of: find.text('Restart daemon…'), matching: find.byType(InkWell)).first;
    expect(tester.widget<InkWell>(restart).onTap, isNull, reason: 'disabled, with the reason under it');

    await tester.scrollUntilVisible(find.text('Permission requests'), 300, scrollable: _page);
    expect(find.text('Permission requests'), findsOneWidget);
    expect(find.text('From a notification you can allow once or deny. Always-allow stays in the app.'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Remove from list…'), 300, scrollable: _page);
    expect(find.text('Remove from list…'), findsOneWidget);
  });
}
