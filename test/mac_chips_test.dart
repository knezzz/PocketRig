import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/chat_cache.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/terminal/transport.dart' show SeatTarget;
import 'package:pocket_rig/ui/agent_panels.dart';
import 'package:pocket_rig/ui/agent_panels_sheet.dart' show PanelsStrip;
import 'package:pocket_rig/ui/chat_screen.dart';
import 'package:pocket_rig/ui/terminal_screen.dart';

import 'golden/fixtures.dart';

/// The cache's media for one chat, as a plain stream: drift's live query leaves timers a widget test can't drain.
class _Cache extends ChatCache {
  _Cache(this.media) : super(NativeDatabase.memory());
  final List<RigMedia> media;
  @override
  Stream<List<RigMedia>> watchChatMedia(String hostId, String key) => Stream.multi((c) => c..add(media)..close());
}

void main() {
  Future<void> open(WidgetTester tester, Widget screen, double width) async {
    isDesktop = true;
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      isDesktop = false;
      chatCache = null;
      agentDockTab.value = DockTab.info;
      tester.view.reset();
    });
    agentPanels.value = const PanelLayout();
    agentPanelsFile = () async => null;
    final store = await installFakes();
    final now = DateTime.now();
    final key = chatKey(seatFromFixture('r-conveyor', 'lead'));
    final cache = _Cache([
      RigMedia('file', '/w/c.dart', null, now, key),
      RigMedia('image', '/w/b.png', null, now, key),
      RigMedia('image', '/w/a.png', null, now, key),
    ]);
    addTearDown(cache.close);
    chatCache = cache;
    SshExec.debugConnect = (_) async => throw StateError('no route to host');
    addTearDown(() => SshExec.debugConnect = null);
    await tester.pumpWidget(MaterialApp(home: phone(store, screen, root: true, width: width, height: 900)));
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// The Mac has no chips at the bottom: files and images are the team's Output tab.
  Future<void> check(WidgetTester tester) async {
    expect(find.byType(AgentPanelDock), findsOneWidget);
    expect(find.byType(PanelsStrip), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  testWidgets('the Mac terminal has no chips under it: files and images are in the team\'s Output tab', (tester) async {
    await open(tester, TerminalScreen(target: SeatTarget('conveyor', seatFromFixture('r-conveyor', 'lead'))), 1200);
    await check(tester);
  });

  testWidgets('the Mac chat has no chips above the composer', (tester) async {
    await open(tester, ChatScreen(rigName: 'conveyor', seat: seatFromFixture('r-conveyor', 'lead'), asChat: true), 1200);
    await check(tester);
  });
}
