import 'package:pocket_rig/ui/agent_view_switch.dart' show AgentViewSwitch;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart' show NativeDatabase;
import 'package:pocket_rig/data/chat_cache.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/ui/answer_bar.dart';
import 'package:pocket_rig/ui/chat/permission_dock.dart';
import 'package:pocket_rig/ui/chat_screen.dart';
import 'package:pocket_rig/ui/rig/seat_sheet.dart' show SeatSheetBody;
import 'package:pocket_rig/ui/loose_agent_screen.dart';
import 'package:pocket_rig/ui/kit.dart' show OptionRow;
import 'package:pocket_rig/ui/theme.dart';

import 'fake_dialog.dart';
import 'golden/fixtures.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// A cache that holds one changed file for one chat key and records which key the Output page asked for.
class _LooseFiles extends ChatCache {
  _LooseFiles(this.key) : super(NativeDatabase.memory());
  final String key;
  String? asked;
  @override
  Stream<List<RigMedia>> watchChatMedia(String hostId, String chatKey) {
    asked = chatKey;
    return Stream.value([RigMedia('file', '/Users/me/code/app/src/rig/router.ts', null, DateTime.now(), key)]);
  }
}

void main() {
  setUp(() => animateStatusSpinners = false);

  testWidgets('the files pill shows the diff and opens every file; the branch PR stays in the git bar', (tester) async {
    final store = await installFakes();
    await tester.pumpWidget(MaterialApp(
        home: phone(store, ChatScreen(rigName: 'conveyor', seat: seatFromFixture('r-conveyor', 'lead'), asChat: true))));
    await _settle(tester);

    expect(find.text('3 files'), findsOneWidget);
    expect(find.text('#42 Retry 409s with backoff'), findsNothing, reason: 'the git bar above already shows it');
    expect(find.textContaining('· PR #42', findRichText: true), findsOneWidget, reason: 'in the git line under the header');

    await tester.tap(find.text('3 files'));
    await _settle(tester);
    expect(find.text('Files changed · 3'), findsNothing, reason: 'no sheet: the chip opens the agent\'s Output page');
    expect(find.text('lead · Output'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a loose agent\'s files pill opens its Output page on Files changed, with its files', (tester) async {
    final store = await installFakes();
    final agent = scratchAgent();
    final cache = _LooseFiles(chatKey(agent.toSeat()));
    chatCache = cache;
    addTearDown(() async {
      chatCache = null;
      await cache.close();
    });
    await tester.pumpWidget(MaterialApp(
        home: phone(store, ChatScreen(rigName: 'no team', seat: agent.toSeat(), loose: agent, rigs: rigsWithSeatsFromFixture(), asChat: true))));
    await _settle(tester);
    await tester.tap(find.text('3 files'));
    await _settle(tester);
    expect(find.text('scratch · Output'), findsOneWidget);
    expect(find.text('Files changed'), findsOneWidget);
    expect(cache.asked, chatKey(agent.toSeat()), reason: 'the loose chat\'s own key');
    expect(find.textContaining('router.ts', findRichText: true), findsWidgets, reason: 'its changed file');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a loose agent\'s menu is lean: terminal, details, kill; files live in the pills', (tester) async {
    final store = await installFakes();
    final agent = scratchAgent();
    await tester.pumpWidget(MaterialApp(
        home: phone(store, ChatScreen(rigName: 'no team', seat: agent.toSeat(), loose: agent, rigs: rigsWithSeatsFromFixture(), asChat: true))));
    await _settle(tester);

    await tester.tap(find.byTooltip('Menu'));
    await _settle(tester);
    expect(find.text('Open terminal'), findsOneWidget);
    expect(find.ancestor(of: find.text('Kill session…'), matching: find.byWidgetPredicate((w) => w is OutlinedButton)), findsOneWidget, reason: 'a red button pinned at the bottom');
    expect(find.widgetWithText(OptionRow, 'Kill session…'), findsNothing);
    expect(find.text('Files changed · 3'), findsNothing, reason: 'the files pill covers them');
    expect(find.textContaining('Artifacts ·'), findsNothing);
    expect(find.textContaining('Pull requests ·'), findsNothing);

    await tester.tap(find.text('Agent details'));
    await _settle(tester);
    expect(find.byType(LooseAgentScreen), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a rig seat\'s ⋯ is the agent list, its Agent details the seat sheet; a loose agent\'s has no seat sheet', (tester) async {
    final store = await installFakes();
    await tester.pumpWidget(MaterialApp(
        home: phone(store, ChatScreen(rigName: 'conveyor', seat: seatFromFixture('r-conveyor', 'lead'), asChat: true))));
    await _settle(tester);
    await tester.tap(find.byTooltip('Menu'));
    await _settle(tester);
    expect(find.byType(SeatSheetBody), findsNothing, reason: 'the list first');
    expect(find.text('Open as chat'), findsNothing, reason: 'the chat is already open');
    expect(find.text('Open as terminal'), findsOneWidget);
    await tester.tap(find.text('Agent details'));
    await _settle(tester);
    expect(find.byType(SeatSheetBody), findsOneWidget);
    expect(find.descendant(of: find.byType(SeatSheetBody), matching: find.text('Chat')), findsNothing, reason: 'the chat is already open: no Chat button in the sheet');
    expect(find.byType(AgentViewSwitch), findsOneWidget, reason: 'Chat | Terminal is the one switch, in the header');
    expect(find.text('Terminal'), findsWidgets);
    await tester.tapAt(const Offset(10, 10)); // the scrim
    await _settle(tester);

    final agent = scratchAgent();
    await tester.pumpWidget(MaterialApp(
        home: phone(store, ChatScreen(rigName: 'no team', seat: agent.toSeat(), loose: agent, rigs: rigsWithSeatsFromFixture(), asChat: true))));
    await _settle(tester);
    await tester.tap(find.byTooltip('Menu'));
    await _settle(tester);
    expect(find.byType(SeatSheetBody), findsNothing);
    expect(find.text('Permissions…'), findsNothing);
    expect(find.text('Compact context…'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a pending permission sits above the message field, which stays usable', (tester) async {
    final store = await installFakes();
    // conveyor's lead waits on a permission in the fixture.
    await tester.pumpWidget(MaterialApp(
        home: phone(store, ChatScreen(rigName: 'conveyor', seat: seatFromFixture('r-conveyor', 'lead'), asChat: true))));
    await _settle(tester);
    expect(find.byType(PermissionDock), findsOneWidget);
    expect(find.byType(AnswerBar), findsOneWidget);
    for (final t in ['Deny', 'Allow once', 'Deny & tell it instead…']) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    final field = find.byType(TextField);
    expect(field, findsOneWidget, reason: 'the message field stays');
    expect(tester.getBottomLeft(find.byType(PermissionDock)).dy, lessThan(tester.getTopLeft(field).dy));
    // A phone with its keyboard up: the card scrolls instead of overflowing, and its answers stay in view.
    tester.view.physicalSize = const Size(390, 500); // 480 before the header took 12 px more (PageHeader's gap above its bottom)
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.enterText(field, 'wait');
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(field, findsOneWidget);
    // Sending while it is open asks first: the words could answer the prompt.
    await tester.tap(find.byTooltip('Send'));
    await _settle(tester);
    expect(find.text('lead wants to run a command'), findsNWidgets(2), reason: 'the dialog names the ask as the card above the field does');
    await tester.tap(find.text('Cancel'));
    await _settle(tester);
    tester.view.physicalSize = const Size(390, 844);
    await _settle(tester);
    expect(find.text('Waiting for you'), findsNothing, reason: 'the request card says it');
    expect(find.text(permissionKeysHint), findsNothing, reason: 'the keyboard hint is for desktop');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('desktop: the docked permission says ⌘↵ / esc, and Esc denies', (tester) async {
    final store = await installFakes();
    final shell = SshExec.debugConnect!;
    SshExec.debugConnect = (h) async =>
        SshExec.fake((cmd) async => isAnswerLook(cmd) ? bashDialogLook('npm run test:integration') : (await shell(h)).run(cmd));
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    // A Mac window: the chat has a dock beside it now (320 of the width), so a phone's 390 is no window for it.
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        home: phone(store, ChatScreen(rigName: 'conveyor', seat: seatFromFixture('r-conveyor', 'lead'), asChat: true), width: 1400, height: 900)));
    await _settle(tester);
    expect(find.text(permissionKeysHint), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settle(tester);
    expect(find.textContaining('✕ Denied'), findsOneWidget);
    expect(find.byType(PermissionDock), findsNothing, reason: 'answered: the composer is back');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the subagents pill counts every subagent the session started and lists them', (tester) async {
    final store = await installFakes();
    Map<String, Object?> agent(String id, String what) => {
          'type': 'assistant',
          'uuid': 'sa-$id',
          'message': {
            'id': 'msa-$id',
            'content': [
              {'type': 'tool_use', 'id': id, 'name': 'Agent', 'input': {'description': what, 'subagent_type': 'Explore', 'prompt': '…'}}
            ]
          }
        };
    extraChatLog = [
      agent('s1', 'Map the router'),
      {'type': 'user', 'uuid': 'sr1', 'message': {'content': [{'type': 'tool_result', 'tool_use_id': 's1', 'content': 'done'}]}},
      agent('s2', 'Find the 409 tests'),
    ];
    await tester.pumpWidget(MaterialApp(
        home: phone(store, ChatScreen(rigName: 'conveyor', seat: seatFromFixture('r-conveyor', 'lead'), asChat: true))));
    await _settle(tester);

    // None runs on the host: marked done, and last in the row.
    expect(find.text('2 subagents done'), findsOneWidget);
    final row = tester.widget<SessionPills>(find.byType(SessionPills));
    expect((row.pills.last as SessionPill).label, '2 subagents done');
    await tester.tap(find.text('2 subagents done'));
    await _settle(tester);
    expect(find.text('Subagents · 2'), findsOneWidget);
    expect(find.widgetWithText(OptionRow, 'Map the router'), findsOneWidget);
    expect(find.widgetWithText(OptionRow, 'Find the 409 tests'), findsOneWidget);
    expect(find.text('Explore · finished'), findsNWidgets(2), reason: 'none runs on the host');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a working agent\'s send button turns into Stop until something is typed', (tester) async {
    final store = await installFakes();
    // conveyor's impl seat is working in the fixture.
    await tester.pumpWidget(MaterialApp(
        home: phone(store, ChatScreen(rigName: 'conveyor', seat: seatFromFixture('r-conveyor', 'impl'), asChat: true))));
    await _settle(tester);
    expect(find.byTooltip('Stop'), findsOneWidget);
    expect(find.text('Queue a message for after this turn…'), findsOneWidget);
    expect(find.byTooltip('Send'), findsNothing);

    await tester.enterText(find.byType(TextField).last, 'also check the 412s');
    await tester.pump();
    expect(find.byTooltip('Send'), findsOneWidget, reason: 'typing queues a message instead');
    expect(find.byTooltip('Stop'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
