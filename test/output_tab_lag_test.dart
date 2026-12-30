import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/chat_cache.dart';
import 'package:pocket_rig/data/fleet.dart' show fleet;
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/ui/rig/output_tab.dart';
import 'package:pocket_rig/ui/theme.dart';

import 'golden/fixtures.dart';

class _Cache extends ChatCache {
  _Cache() : super(NativeDatabase.memory());
  final files = StreamController<List<RigMedia>>.broadcast();
  @override
  Stream<List<RigMedia>> watchRigMedia(String hostId, String rigId, {bool artifacts = false}) =>
      artifacts ? Stream.value(const []) : files.stream;
}

RigMedia _file(int i) => RigMedia('file', '/w/src/a_rather_long_folder_name/another_one/file_$i.dart', null, DateTime.now(), 'r-conveyor/lead');

void main() {
  late _Cache cache;
  setUp(() => animateStatusSpinners = false);
  tearDown(() async {
    chatCache = null;
    await cache.close();
  });

  final shown = ValueNotifier(true);
  final rows = find.textContaining('.dart', skipOffstage: false);

  Future<void> open(WidgetTester tester, {bool visible = true, String? section}) async {
    shown.value = visible;
    cache = _Cache();
    chatCache = cache;
    final store = await installFakes();
    SshExec.debugConnect = (_) async => SshExec.fake((c) async => fakeShell(c));
    addTearDown(() => SshExec.debugConnect = null);
    await tester.pumpWidget(MaterialApp(
        home: phone(
            store,
            Scaffold(
                body: ValueListenableBuilder(
                    valueListenable: shown,
                    builder: (context, on, child) => TickerMode(enabled: on, child: OutputTab(rigId: 'r-conveyor', section: section)))))));
    await tester.pump();
    cache.files.add([for (var i = 0; i < 500; i++) _file(i)]);
    await tester.pump();
    await tester.pump();
  }

  void feedUpdate() {
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    fleet.feedFor(homelab).notifyListeners();
  }

  testWidgets('hidden, a feed or media change builds no rows; shown, the latest are there', (tester) async {
    await open(tester, visible: false);
    final measured = debugPathMeasures;
    feedUpdate();
    cache.files.add([_file(1000)]);
    await tester.pump();
    await tester.pump();
    expect(rows, findsNothing);
    expect(debugPathMeasures, measured);
    shown.value = true;
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('file_1000.dart'), findsOneWidget);
  });

  testWidgets('of 500 files only the rows near the screen are built, and an unchanged row is not measured again', (tester) async {
    await open(tester);
    expect(rows.evaluate().length, inInclusiveRange(5, 30));
    final measured = debugPathMeasures;
    final watch = Stopwatch()..start();
    for (var i = 0; i < 20; i++) {
      feedUpdate();
      await tester.pump();
    }
    debugPrint('20 feed updates with 500 files: ${watch.elapsedMilliseconds} ms');
    expect(debugPathMeasures, measured);
  });

  testWidgets('the scroll position and a closed section survive hiding', (tester) async {
    await open(tester);
    final position = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    Future<void> hideAndShow() async {
      shown.value = false;
      await tester.pump();
      feedUpdate();
      shown.value = true;
      await tester.pump();
    }

    await tester.drag(find.byType(Scrollable).first, const Offset(0, -2000));
    await tester.pump(const Duration(seconds: 1));
    final at = position.pixels;
    await hideAndShow();
    expect(position.pixels, at);

    // Images is under the 500 files: go to the end, close it.
    for (var i = 0; i < 3; i++) {
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
    }
    expect(find.text('No images yet'), findsOneWidget);
    await tester.tap(find.text('Images'));
    await tester.pump();
    expect(find.text('No images yet'), findsNothing);
    await hideAndShow();
    expect(find.text('Images'), findsOneWidget);
    expect(find.text('No images yet'), findsNothing);
  });

  testWidgets('opening on a section under 500 files scrolls to it', (tester) async {
    await open(tester, section: 'Shells');
    await tester.pump();
    expect(find.text('Shells').hitTestable(), findsOneWidget);
  });

  testWidgets('a jump to the end of many images reads only the ones it lands on, and no row is cut', (tester) async {
    await open(tester);
    var connects = 0;
    SshExec.debugConnect = (_) async {
      connects++;
      return SshExec.fake((c) async => c.startsWith('readable ') ? [for (var i = 0; i < 800; i++) i].join('\n') : fakeShell(c));
    };
    cache.files.add([
      for (var i = 0; i < 30; i++) _file(i),
      for (var i = 0; i < 800; i++) RigMedia('image', '/w/shots/jump_$i.png', null, DateTime.now(), 'r-conveyor/lead'),
    ]);
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }
    final position = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    for (var i = 0; i < 3; i++) {
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
    }
    expect(connects, lessThan(40));
    expect(tester.takeException(), isNull);
  });

  testWidgets('at a larger text size the rows of a section are one height and none overflows', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester);
    final names = find.textContaining('.dart');
    final tops = [for (var i = 0; i < 4; i++) tester.getTopLeft(names.at(i)).dy];
    expect({for (var i = 1; i < 4; i++) tops[i] - tops[i - 1]}, hasLength(1));
    expect(tops[1] - tops[0], greaterThan(56));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tab lands only on painted rows, never on the row the height is taken from', (tester) async {
    await open(tester);
    cache.files.add([
      for (var i = 0; i < 2; i++) _file(i),
      for (var i = 0; i < 2; i++) RigMedia('image', '/w/shots/tab_$i.png', null, DateTime.now(), 'r-conveyor/lead'),
    ]);
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }
    Focus.of(tester.element(find.text('Files changed'))).requestFocus();
    await tester.pump();
    // Past both file rows, the Images header and both image rows (a thumbnail and the row each).
    for (var i = 0; i < 8; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'Tab ${i + 1}');
      final focused = FocusManager.instance.primaryFocus!.context!.widget;
      expect(find.byWidget(focused).hitTestable(), findsOneWidget, reason: 'Tab ${i + 1} landed on a row that is not painted');
    }
  });
}
