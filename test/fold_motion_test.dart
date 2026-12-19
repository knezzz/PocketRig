
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/chat/transcript.dart' show ToolCall;
import 'package:pocket_rig/ui/chat/message_views.dart' show ToolGroup;
import 'package:pocket_rig/ui/desktop_shell.dart' show AppShell;
import 'package:pocket_rig/ui/reveal.dart';
import 'package:pocket_rig/ui/theme.dart' show kEaseOut;

import 'desktop_test.dart' show pumpDesktop;
import 'golden/fixtures.dart';

/// The home's host fold and the sidebar's project fold run through Reveal in both directions: part open 100 ms in.
void main() {
  Future<void> load(WidgetTester tester) async {
    final store = await installFakes();
    AppShell.debugStartOnTeams = true;
    await pumpDesktop(tester, store, width: 1100);
    for (var i = 0; i < 5 && find.text('conveyor').evaluate().length < 2; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
  }

  // The height of the nearest Reveal around the rig's name inside [area].
  double height(WidgetTester tester, Finder area) =>
      tester.getSize(find.ancestor(of: find.descendant(of: area, matching: find.text('conveyor')), matching: find.byType(Reveal)).first).height;

  testWidgets('the sidebar project fold (the chevron) is part open 100 ms in, closing and opening', (tester) async {
    await load(tester);
    final sidebar = find.byKey(const ValueKey('sidebar'));
    final key = Fleet.folderKey(homelab, '/Users/me/code/app');
    fleet.setView(key, RigView.all);
    await tester.pump(const Duration(milliseconds: 300));
    final full = height(tester, sidebar);
    // Three taps: all > collapsed.
    await tester.tap(find.descendant(of: sidebar, matching: find.byTooltip('app showing all agents')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(height(tester, sidebar), inExclusiveRange(0, full), reason: 'closing: part way, the rows still there');
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.descendant(of: sidebar, matching: find.text('conveyor')), findsNothing);
    await tester.tap(find.descendant(of: sidebar, matching: find.byTooltip('app collapsed')));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(height(tester, sidebar), inExclusiveRange(0, full), reason: 'opening: part way, not in one frame');
    await tester.pump(const Duration(milliseconds: 150));
    expect(height(tester, sidebar), greaterThan(0));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a finished tool group (\'5 tool calls\') opens and folds through Reveal: part open mid-way both ways', (tester) async {
    ToolCall read(String f) => ToolCall(f, null, id: f, name: 'Read', input: {'file_path': f})..result = 'b';
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ListView(children: [ToolGroup([for (final f in 'abcde'.split('')) read('$f.dart')])]))));
    double height() => tester.getSize(find.descendant(of: find.byType(ToolGroup), matching: find.byType(Reveal)).first).height;
    // The whole height first, to know the cap point against.
    await tester.tap(find.text('5 tool calls'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final full = height();
    await tester.tap(find.text('5 tool calls'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('a.dart'), findsNothing);
    Reveal.frameStepCap = const Duration(milliseconds: 40);
    addTearDown(() => Reveal.frameStepCap = null);
    await tester.tap(find.text('5 tool calls'));
    await tester.pump();
    expect(find.text('a.dart'), findsOneWidget, reason: 'built before it grows');
    expect(height(), 0);
    await tester.pump(const Duration(milliseconds: 70)); // the clock starts: time zero
    await tester.pump(const Duration(milliseconds: 70)); // a stalled frame: 40 ms of the 200, not 70
    final mid = height();
    expect(mid, inExclusiveRange(0, full * kEaseOut.transform(40 / 200) + 1), reason: 'no further than the cap point: $mid');
    Reveal.frameStepCap = null;
    await tester.pump(const Duration(milliseconds: 300));
    expect(height(), full);
    expect(mid, lessThan(full));
    await tester.tap(find.text('5 tool calls'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(height(), inExclusiveRange(0, full), reason: 'folding: part way');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('a.dart'), findsNothing);
  });

  testWidgets('Reveal: a child taller than the window grows over the window\'s height, so the open is not one frame', (tester) async {
    // The host list in the release demo is ~1600 px in an 800 px window: 0.34 of it (the first frame) already filled the screen.
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Widget host(bool open) => MaterialApp(home: Scaffold(body: SingleChildScrollView(child: Reveal(open: open, child: const SizedBox(height: 3000, child: Text('tall'))))));
    await tester.pumpWidget(host(false));
    await tester.pumpWidget(host(true));
    await tester.pump();
    await tester.pump();
    final hs = <double>[];
    for (var i = 0; i < 14; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      hs.add(tester.getSize(find.byType(Reveal)).height);
    }
    expect([for (final h in hs) if (h > 0 && h < 600) h].length, greaterThanOrEqualTo(2), reason: 'two or more frames part way on screen: $hs');
    expect(hs.last, 3000, reason: 'and the whole child at rest');
  });

  testWidgets('Reveal: a child under a header partway down a short viewport grows over the room below its top, so the steps land on screen', (tester) async {
    // The Rigs home: only ~337 px is visible below the host header; 0.34 of the list was 72% of that on the first step.
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Widget host(bool open) => MaterialApp(
        home: Scaffold(
            body: Column(children: [
          const SizedBox(height: 200),
          Expanded(child: ListView(children: [Reveal(open: open, child: const SizedBox(height: 3000, child: Text('tall')))])),
        ])));
    await tester.pumpWidget(host(false));
    await tester.pumpWidget(host(true));
    await tester.pump();
    await tester.pump();
    final seen = <double>[];
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      seen.add(tester.getSize(find.byType(Reveal)).height.clamp(0, 400).toDouble()); // the room: 600 - 200
    }
    expect(seen.where((h) => h > 0 && h < 400).length, greaterThanOrEqualTo(6), reason: 'six or more frames part way on screen: $seen');
    expect(seen.firstWhere((h) => h > 0), lessThan(400 * .45), reason: 'a first step well short of the room: $seen');
  });

  testWidgets('Reveal: a slow first build or a stall does not advance the open: one frame moves the clock at most frameStepCap', (tester) async {
    Reveal.frameStepCap = const Duration(milliseconds: 40);
    addTearDown(() => Reveal.frameStepCap = null);
    Widget host(bool open) => MaterialApp(home: Scaffold(body: Reveal(open: open, child: const SizedBox(height: 100, child: Text('body')))));
    await tester.pumpWidget(host(false));
    await tester.pumpWidget(host(true)); // the child is built here, at no height
    expect(tester.getSize(find.byType(Reveal)).height, 0);
    await tester.pump(const Duration(milliseconds: 90)); // the clock starts after the frame that drew the child: a slow build is not on it
    expect(tester.getSize(find.byType(Reveal)).height, 0, reason: 'the first tick is time zero, however late the frame');
    await tester.pump(const Duration(milliseconds: 150)); // a stall: 150 ms between two frames
    final h = tester.getSize(find.byType(Reveal)).height;
    expect(h, closeTo(100 * kEaseOut.transform(40 / 200), 1), reason: 'moved by 40 ms of the 200, not 150: $h');
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.getSize(find.byType(Reveal)).height, 100, reason: 'and it gets there');
  });
}
