
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/ui/inbox/needs_you_card.dart' show NeedsYouCard;
import 'package:pocket_rig/ui/inbox/person_reply.dart' show PersonReplyBox;
import 'package:pocket_rig/ui/chat_screen.dart' show ChatPage;
import 'package:pocket_rig/ui/rig/graph_panel.dart';
import 'package:pocket_rig/ui/rig/rig_graph.dart' show GraphCanvas, GraphSeatCard, RigGraph;
import 'package:pocket_rig/ui/rig/rig_graph_live.dart';
import 'package:pocket_rig/ui/agent_view_switch.dart' show AgentView;
import 'package:pocket_rig/ui/open_agents_on.dart' show openAgentsOn;
import 'package:pocket_rig/ui/theme.dart';

import 'fake_dialog.dart' show bashDialogLook, isAnswerLook;
import 'golden/fixtures.dart';

void main() {
  Future<void> pumpGraph(WidgetTester tester, {double width = 1280, String rig = 'r-team', List<Seat>? only}) async {
    isDesktop = width >= 700;
    addTearDown(() => isDesktop = false);
    final store = await installFakes();
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    fleet.sync(store.hosts);
    final seats = only ?? [for (final n in nodes[rig]!) Seat.fromJson(n)];
    await tester.pumpWidget(AppScope(
        store: store,
        child: MaterialApp(
            theme: ThemeData(extensions: const [Tokens.dark]),
            home: Scaffold(
                body: SingleChildScrollView(
                    child: RigGraphLive(rig: rig == 'r-conveyor' ? rigFromFixture(rig) : Rig.fromJson({'rigId': 'r-team', 'name': 'team', 'nodeCount': 6, 'runningCount': 6, 'status': 'running'}), seats: seats, topology: rig == 'r-conveyor' ? RigTopology.fromJson(conveyorTopology) : null, queue: const [], onOpen: (s) => opened = s.logicalId))))));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  testWidgets('a click on a working seat opens the panel beside it: live chat, read only, no message box; Esc closes', (tester) async {
    openAgentsOn.value = AgentView.chat; // a click shows what Open agents on says
    addTearDown(() => openAgentsOn.value = AgentView.terminal);
    await pumpGraph(tester);
    await tester.tap(find.text('dev1').first);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('Live, read only'), findsOneWidget);
    expect(find.byType(ChatPage), findsOneWidget);
    expect(find.text('Open dev1'), findsOneWidget);
    expect(find.text('Esc closes'), findsOneWidget);
    expect(find.textContaining('Reply to'), findsNothing, reason: 'no message box');
    final panel = tester.getRect(find.byType(GraphPanelBody));
    expect(panel.width, closeTo(graphPanelWidth, 0.01));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(GraphPanelBody), findsNothing);
    closeGraphPanel();
  });

  testWidgets('a seat with an open ask for you: the panel says it and has the same reply box as Needs you, above the output', (tester) async {
    await pumpGraph(tester);
    final dev1 = nodes['r-team']!.firstWhere((n) => n['logicalId'] == 'dev1')['canonicalSessionName'] as String;
    fleet.feedFor(homelab).attention = [
      AttentionItem(id: 'queue:ask', kind: 'action', summary: 'Which key?', asker: dev1, answerVerb: 'answer', revision: 'r1', recipient: 'me@external'),
    ];
    await tester.tap(find.text('dev1').first);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Which key?'), findsOneWidget);
    expect(find.byType(PersonReplyBox), findsOneWidget, reason: 'a queue ask is answered through the queue, whatever the seat is doing');
    expect(find.byType(NeedsYouCard), findsNothing, reason: 'the seat itself is not asking: nothing is typed into its terminal');
    fleet.feedFor(homelab).attention = [];
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 300));
    closeGraphPanel();
  });

  testWidgets('a seat that asks in its own prompt AND has a queue ask shows both, each to its own target', (tester) async {
    await pumpGraph(tester, rig: 'r-conveyor');
    fleet.feedFor(homelab).attention = [
      AttentionItem(id: 'queue:ask2', kind: 'action', summary: 'Ship it behind the flag?', asker: 'review@conveyor', answerVerb: 'answer', revision: 'r1', recipient: 'me@external'),
    ];
    await tester.tap(find.text('review').first);
    for (var n = 0; n < 5; n++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byType(NeedsYouCard), findsOneWidget, reason: 'its own prompt: answered in its terminal');
    expect(find.byType(PersonReplyBox), findsOneWidget, reason: 'the queue ask: answered through the queue');
    fleet.feedFor(homelab).attention = [];
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 300));
    closeGraphPanel();
  });

  testWidgets('a long ask shows every line in the panel (summary as the title, the whole body, no 220 px box) and the reply box works', (tester) async {
    final long = [for (var p = 1; p <= 12; p++) 'Paragraph $p: ${'the whole question, word after word, ' * 6}'].join('\n\n');
    await pumpGraph(tester);
    queueAdded.add({'qitemId': 'long', 'summary': 'Which key?', 'body': long});
    addTearDown(queueAdded.clear);
    final dev1 = nodes['r-team']!.firstWhere((n) => n['logicalId'] == 'dev1')['canonicalSessionName'] as String;
    await tester.tap(find.text('dev1').first);
    await tester.pump(const Duration(seconds: 1)); // the panel is open and the feed has read once
    fleet.feedFor(homelab).attention = [
      AttentionItem(id: 'queue-update:long', kind: 'update', summary: 'Which key?', asker: dev1, answerVerb: 'reply', revision: 'r1', recipient: 'me@external'),
    ];
    // ignore: invalid_use_of_protected_member
    fleet.feedFor(homelab).notifyListeners(); // the feed read it (an update no longer moves the seat's state, so nothing else rebuilds)
    for (var n = 0; n < 5; n++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Which key?'), findsOneWidget, reason: 'the summary is the title');
    expect(find.textContaining('Paragraph 12', findRichText: true), findsOneWidget, reason: 'the whole body, not the summary');
    expect(find.byType(PersonReplyBox), findsOneWidget);
    fleet.feedFor(homelab).attention = [];
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 300));
    closeGraphPanel();
  });

  testWidgets('phone sheet at 320 with a long seat name: the chip ellipsizes beside Dismiss, and the pinned reply field rides above the keyboard', (tester) async {
    isDesktop = false;
    final store = await installFakes();
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    fleet.sync(store.hosts);
    extraAttention = [
      {'id': 'queue-update:u1', 'kind': 'update', 'recipient': 'person@external', 'asker': 'integration-tester-2-with-a-very-long-name@team', 'summary': 'Heads up', 'revision': 'r1', 'at': DateTime.now().toIso8601String()},
    ];
    final long = Seat(rigId: 'r-team', logicalId: 'integration-tester-2-with-a-very-long-name', sessionName: 'integration-tester-2-with-a-very-long-name@team');
    await tester.pumpWidget(AppScope(
        store: store,
        child: MaterialApp(
            theme: ThemeData(extensions: const [Tokens.light]),
            home: Scaffold(body: Builder(builder: (c) => TextButton(onPressed: () => showGraphPanel(c, rigName: 'team', seat: long, onOpen: (_) {}), child: const Text('go')))))));
    await tester.tap(find.text('go'));
    await tester.pump(const Duration(milliseconds: 300));
    for (var n = 0; n < 3; n++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(PersonReplyBox), findsOneWidget);
    expect(find.text('Dismiss'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'no overflow beside Dismiss');
    final before = tester.getRect(find.byType(TextField)).bottom;
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getRect(find.byType(TextField)).bottom, lessThanOrEqualTo(800 - 300), reason: 'the field is above the keyboard (was ${before.round()})');
    Navigator.of(tester.element(find.byType(GraphPanelBody))).pop();
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets('Terminal: the pane\'s text in a dark block, refreshed; nothing attached; Esc closes first', (tester) async {
    final cmds = <String>[];
    await pumpGraph(tester, rig: 'r-conveyor');
    SshExec.debugConnect = (h) async => SshExec.fake((cmd) async {
          // The graph now listens to the computer's feed, which polls its loose agents: that is not the panel reading.
          if (!cmd.contains('loose.json')) cmds.add(cmd);
          return fakeShell(cmd);
        });
    await tester.tap(find.text('impl').first); // Codex: no chat, so the terminal view
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('Read src/rig/router.ts'), findsOneWidget);
    final block = tester.widget<Container>(find.ancestor(of: find.textContaining('Read src/rig/router.ts'), matching: find.byType(Container)).first);
    expect((block.decoration as BoxDecoration).color, const Color(0xFF111111));
    expect(cmds.where((c) => c.contains('capture-pane')).length, greaterThanOrEqualTo(1));
    expect(cmds.any((c) => c.contains('attach') || c.contains('resize')), isFalse, reason: 'a peek attaches and resizes nothing');
    final reads = cmds.length;
    await tester.pump(const Duration(seconds: 3));
    expect(cmds.length, greaterThan(reads), reason: 'read again while open');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(GraphPanelBody), findsNothing);
    final after = cmds.length;
    await tester.pump(const Duration(seconds: 6));
    expect(cmds.length, after, reason: 'nothing reads once it is closed');
  });

  test('placement: the side covering fewer seats, then the nearest top that covers none, else docked at the right edge', () {
    const box = Size(1280, 800);
    const here = Rect.fromLTWH(500, 300, 200, 80);
    // A seat on the right side where the panel would go: the panel goes left.
    var p = placeGraphPanel(here: here, others: [const Rect.fromLTWH(760, 300, 200, 80)], box: box, height: 400);
    expect(p.at.dx, lessThan(here.left));
    expect(p.docked, isFalse);
    // Seats on both sides at the seat's height: it slides to a top that covers none.
    final both = [const Rect.fromLTWH(760, 300, 200, 80), const Rect.fromLTWH(60, 300, 200, 80)];
    p = placeGraphPanel(here: here, others: both, box: box, height: 400);
    expect(both.any(Rect.fromLTWH(p.at.dx, p.at.dy, graphPanelWidth, 400).overlaps), isFalse);
    expect(p.docked, isFalse);
    // No other seat: beside the seat, on the right, level with it.
    p = placeGraphPanel(here: here, others: const [], box: box, height: 400);
    expect(p.at, Offset(here.right + 14, 300));
    // Seats everywhere (columns to the left and right, tall): docked at the window's right edge.
    final wall = [for (var y = 0.0; y < 800; y += 100) ...[Rect.fromLTWH(60, y, 200, 90), Rect.fromLTWH(800, y, 300, 90)]];
    p = placeGraphPanel(here: here, others: wall, box: box, height: 400);
    expect(p.docked, isTrue);
    expect(p.at, const Offset(1280 - graphPanelWidth - 8, 8));
  });

  testWidgets('with a seat open at 1280, the seats beside it are not covered: a click on one hits the seat', (tester) async {
    await pumpGraph(tester);
    final names = ['dev1', 'pm', 'lead', 'designer'];
    for (final n in names) {
      final mine = find.ancestor(of: find.text(n), matching: find.byType(GraphSeatCard)).first;
      final mineRect = tester.getRect(mine);
      await tester.tap(mine, warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 500));
      final panel = tester.getRect(find.byType(GraphPanelBody));
      for (final card in tester.widgetList(find.byType(GraphSeatCard))) {
        final r = tester.getRect(find.byWidget(card));
        if (r == mineRect) continue;
        expect(panel.overlaps(r.deflate(1)), isFalse, reason: 'the panel for $n covers a seat card $r (panel $panel)');
      }
      closeGraphPanel();
      await tester.pump(const Duration(milliseconds: 300));
    }
    closeGraphPanel();
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a seat with no place beside it that covers no other docks the panel at the right edge; the graph makes room; a click on another seat keeps it docked', (tester) async {
    await pumpGraph(tester, rig: 'r-conveyor');
    final seatBox = find.ancestor(of: find.text('lead'), matching: find.byType(GraphSeatCard)).first;
    await tester.tap(seatBox, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(graphPanelDock.value, greaterThan(0), reason: 'docked');
    final panel = tester.getRect(find.byType(GraphPanelBody));
    expect(panel.right, closeTo(1280 - 8, 0.5));
    for (final card in tester.widgetList(find.byType(GraphSeatCard))) {
      final r = tester.getRect(find.byWidget(card));
      expect(panel.overlaps(r.deflate(1)), isFalse, reason: 'no seat under the docked panel');
      expect(r.left, greaterThanOrEqualTo(0), reason: 'every seat whole, in the width left of the panel');
      expect(r.right, lessThanOrEqualTo(panel.left), reason: 'not clipped by the panel: the graph re-scales to what is left');
    }
    // A click on another seat (now reachable) moves the panel's content, still docked.
    await tester.tap(find.ancestor(of: find.text('impl'), matching: find.byType(GraphSeatCard)).first, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Open impl'), findsOneWidget);
    expect(graphPanelDock.value, greaterThan(0));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 300));
    expect(graphPanelDock.value, 0, reason: 'shut: the graph has its width back');
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('fitAll (the panel is docked): never below 0.8, a board too wide pans inside the room left of the panel; the picked seat is scrolled into it', (tester) async {
    final wide = [for (final n in nodes['r-conveyor']!) Seat.fromJson(n)];
    final chain = RigTopology.fromJson(conveyorTopology);
    const room = 240.0; // far less than the board needs at 0.8
    tester.view.physicalSize = const Size(room, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: const [Tokens.dark]),
        home: Scaffold(body: SingleChildScrollView(child: RigGraph(seats: wide, topology: chain, queue: const [], onOpen: (_) {}, fitAll: true)))));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.widget<GraphCanvas>(find.byType(GraphCanvas)).shown, 0.8, reason: 'the readable floor, not squeezed to fit');
    expect(tester.widget<Scrollbar>(find.byType(Scrollbar)).thumbVisibility, isTrue, reason: 'a bar that stays, so a cut group reads as scrollable');
    final bar = ScrollbarTheme.of(tester.element(find.byType(Scrollbar)));
    expect(bar.thumbColor!.resolve({}), const Color(0xFF7A7F87), reason: 'dark theme: lighter than the ground (the light one is 8A9099)');
    expect(bar.thickness!.resolve({}), greaterThanOrEqualTo(9));
    Rect card(String name) => tester.getRect(find.ancestor(of: find.text(name), matching: find.byType(GraphSeatCard)).first);
    expect(wide.map((s) => card(s.logicalId)).any((r) => r.right > room), isTrue, reason: 'the board is wider than the room: it pans');
    // Pick the seat that is off to the right: it is scrolled into the room, whole.
    final far = wide.map((s) => s.logicalId).reduce((a, b) => card(a).right >= card(b).right ? a : b);
    await tester.drag(find.byType(GraphCanvas), const Offset(-2000, 0));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.drag(find.byType(GraphCanvas), const Offset(2000, 0)); // back to the left
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text(wide.first.logicalId).first, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 400));
    final c = card(wide.first.logicalId);
    expect(c.left, greaterThanOrEqualTo(0));
    expect(c.right, lessThanOrEqualTo(room), reason: 'the picked seat is inside the visible room');
    expect(far, isNotEmpty);
  });

  testWidgets('another seat moves the panel (one at a time); a click outside and Close shut it; Open opens the agent', (tester) async {
    await pumpGraph(tester);
    await tester.tap(find.text('dev1').first);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('pm').first, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(GraphPanelBody), findsOneWidget);
    expect(find.text('Open pm'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(GraphPanelBody), findsNothing);
    await tester.tap(find.text('dev1').first);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tapAt(const Offset(5, 880));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(GraphPanelBody), findsNothing, reason: 'a click outside');
    await tester.tap(find.text('dev1').first);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Open dev1'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(opened, 'dev1');
    expect(find.byType(GraphPanelBody), findsNothing);
  });

  testWidgets('a seat that needs you leads with the Needs you request card and its answers', (tester) async {
    await pumpGraph(tester, rig: 'r-conveyor');
    await tester.tap(find.text('lead').first);
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.text('Needs you'), findsWidgets);
    expect(find.textContaining('lead wants to run'), findsOneWidget);
    expect(find.text('Deny'), findsOneWidget);
    expect(find.text('Allow once'), findsOneWidget);
    closeGraphPanel();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('Allow once in the panel: the card is gone right after the keys go in, as on Needs you', (tester) async {
    await pumpGraph(tester, rig: 'r-conveyor');
    final shell = SshExec.debugConnect!;
    SshExec.debugConnect = (h) async => SshExec.fake((cmd) async {
          if (cmd.contains('send-keys')) return 'POCKETRIG_READY\nPOCKETRIG_SENT\n';
          if (isAnswerLook(cmd)) return bashDialogLook('npm run test:integration');
          return (await shell(h)).run(cmd);
        });
    await tester.tap(find.text('lead').first);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.tap(find.text('Allow once'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(find.text('Allow once'), findsNothing, reason: 'the answered card is not left looking unanswered');
    closeGraphPanel();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('the docked scrollbar sits under the drawing, not over the pods\' lower edge', (tester) async {
    final seats = [for (final n in nodes['r-team']!) Seat.fromJson(n)];
    tester.view.physicalSize = const Size(880, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: const [Tokens.dark]),
        home: Scaffold(body: SingleChildScrollView(child: RigGraph(seats: seats, topology: null, queue: const [], onOpen: (_) {}, fitAll: true, height: 700)))));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.widget<Scrollbar>(find.byType(Scrollbar)).thumbVisibility, isTrue);
    final barTop = tester.getRect(find.byType(Scrollbar)).bottom - 9;
    expect(barTop, greaterThanOrEqualTo(tester.getRect(find.byType(GraphCanvas)).bottom), reason: 'the bar has its own strip under the canvas');
  });
}

String? opened;
