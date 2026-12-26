import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/clock.dart';
import 'package:pocket_rig/data/host_stats.dart';
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/ui/computer_page.dart';
import 'package:pocket_rig/ui/desktop_shell.dart' show AppShell;

import 'golden/fixtures.dart';
import 'host_switch_test.dart' show daemonFor;

HostSample _sample(DateTime at, {double cpu = 20}) =>
    HostSample(at: at, memUsed: 8 << 30, memTotal: 16 << 30, diskUsed: 100 << 30, diskTotal: 400 << 30, cpu: cpu, load: 1.5, cores: 8);

void main() {
  testWidgets('Overview: the numbers of the last reading, a Hour | Day | Week switch, and a computer that stopped answering is greyed with when', (tester) async {
    final store = await installFakes();
    pinFixtureClock();
    final now = appNow().toUtc();
    hostStats.clear(homelab);
    hostStats.putForTest(homelab, _sample(now.subtract(const Duration(minutes: 5)), cpu: 31));
    final dead = HostSampler(hostStats, () => const [], read: (_) async => throw StateError('down'));
    await tester.pumpWidget(AppScope(store: store, child: MaterialApp(home: ComputerPage(host: homelab, sampler: dead))));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('50%'), findsOneWidget, reason: 'memory 8 of 16 GB');
    expect(find.text('25%'), findsOneWidget, reason: 'storage 100 of 400 GB');
    expect(find.text('31%'), findsOneWidget, reason: 'CPU');
    expect(find.text('Now'), findsOneWidget);
    for (final r in ['Hour', 'Day', 'Week']) {
      expect(find.text(r), r == 'Week' ? findsWidgets : findsOneWidget); // Week is also a Plan usage row when a plan is read
    }
    await tester.tap(find.text('Week').first); // the switch comes before the cards
    await tester.pump();

    // The last reading is three hours old: the numbers stay, greyed, with the time.
    hostStats.clear(homelab);
    hostStats.putForTest(homelab, _sample(now.subtract(const Duration(hours: 3))));
    hostStats.changed.value++;
    await tester.pump();
    expect(find.textContaining('Offline · last numbers'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the computer page has the host actions menu (⋯) in its header', (tester) async {
    final store = await installFakes();
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppScope(store: store, child: MaterialApp(home: ComputerPage(host: homelab, sampler: HostSampler(hostStats, () => const [], read: (_) async => throw StateError('down'))))));
    await tester.pump();
    await tester.tap(find.byTooltip('More for ${homelab.name}'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Rescan'), findsWidgets);
    expect(find.text('Schedules'), findsOneWidget, reason: 'only the page\'s own tab: a menu row would open a second page');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the sidebar lists each computer: the arrow folds its projects (kept in the store), the name opens its page', (tester) async {
    final store = await installFakes();
    OpenRigClient.factory = (h) => OpenRigClient(h, httpClient: daemonFor('alpha'), eventSource: ({rigId, replay, lastEventId}) => const Stream.empty());
    await tester.binding.setSurfaceSize(const Size(390, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() => store.hostFolds.clear());
    await tester.pumpWidget(AppScope(store: store, child: const MaterialApp(home: AppShell())));
    await tester.pumpAndSettle();
    await openDrawer(tester);
    expect(find.text('Computers'), findsOneWidget);
    expect(find.text('All computers'), findsNothing);
    final inDrawer = find.descendant(of: find.byType(Drawer), matching: find.text('alpha'));
    expect(inDrawer, findsNWidgets(2), reason: 'both computers list the project');

    final fold = find.bySemanticsLabel('Fold ${homelab.name}');
    expect(fold, findsOneWidget);
    expect(tester.getSize(fold).height, greaterThanOrEqualTo(44), reason: 'a 44 px target');
    await tester.tap(fold);
    await tester.pumpAndSettle();
    expect(inDrawer, findsOneWidget, reason: 'homelab\'s project folds away, the other computer keeps its');
    expect(store.hostFolds, contains(homelab.id));
    expect(find.bySemanticsLabel('Open ${homelab.name}'), findsOneWidget);

    await tester.tap(find.text(homelab.name).first);
    await tester.pumpAndSettle();
    expect(find.byType(ComputerPage), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
  });
}
