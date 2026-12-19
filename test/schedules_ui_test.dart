import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pocket_rig/ui/desktop_shell.dart' show AppShell;
import 'package:pocket_rig/ui/host_actions.dart' show showHostActions;
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/data/schedules.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/ui/host_actions.dart';
import 'package:pocket_rig/ui/kit.dart' show NavRow;
import 'package:pocket_rig/ui/project_screen.dart';
import 'package:pocket_rig/ui/schedules.dart';

import 'desktop_test.dart' show pumpDesktop;
import 'golden/fixtures.dart';

String entry(String id, String task, {String folder = '/Users/me/code/app', String agent = 'claude', bool loaded = true, bool paused = false, String? last}) =>
    'pr-json ${jsonEncode(Schedule(id: id, agent: agent, folder: folder, task: task, at: '03:00', paused: paused).toJson())}\n'
    '${loaded ? 'pr-loaded\n' : ''}${last == null ? '' : 'pr-last 2026-12-10T03:00 $last\n'}';

final list = 'pr-now 2026-12-10T13:45 +0100 CET\npr-home /Users/me\n'
    '${entry('a', 'Check build', last: 'Started')}'
    '${entry('b', 'Weekly check', paused: true, loaded: false)}'
    '${entry('c', 'Clean worktrees', loaded: false)}'
    '${entry('d', 'Elsewhere', folder: '/Users/me/code/other', last: 'Failed: folder not found')}'
    'pr-done\n';

void main() {
  late List<String> commands;
  late List<String> inputs;

  Future<void> show(WidgetTester tester, Widget child, {Size size = const Size(1000, 1400), String? listed}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = await installFakes();
    commands = [];
    inputs = [];
    SshExec.debugConnect = (h) async {
      late final SshExec ssh;
      return ssh = SshExec.fake((c) async {
        commands.add(c);
        if (ssh.fakeInput case final input?) inputs.add(input);
        ssh.fakeInput = null;
        if (c.contains('pr-json')) return listed ?? list;
        if (c.contains('pr-')) return 'pr-home /Users/me\npocketrig-schedule-ok\n';
        if (c.contains('pocketrig-schedule-ok')) return 'pocketrig-schedule-ok\n';
        return fakeShell(c);
      });
    };
    addTearDown(() => SshExec.debugConnect = null);
    await tester.pumpWidget(MaterialApp(home: phone(store, child)));
    await tester.pumpAndSettle();
  }

  Widget section(Host host, {String? folder}) =>
      Scaffold(body: SingleChildScrollView(child: SchedulesSection(host: host, folder: folder)));

  testWidgets('a computer lists every schedule with its next and last run and the actions that fit its state', (tester) async {
    final store = await installFakes();
    await show(tester, section(store.hosts.first));
    expect(find.text('Schedules · 4'), findsOneWidget);
    expect(find.text('Runs when the computer is awake. Times are CET, this computer\'s.'), findsOneWidget);
    expect(find.text('Started 03:00 today'), findsOneWidget);
    expect(find.text('Failed: folder not found'), findsOneWidget);
    expect(find.text('Not installed on this computer'), findsOneWidget);
    expect(find.text('Paused'), findsOneWidget);
    expect(find.text('app · ~/code/app'), findsNWidgets(3));
    expect(find.text('Resume'), findsOneWidget);
    expect(find.text('Repair'), findsOneWidget);
    expect(find.text('Pause'), findsNWidgets(2));
    expect(find.text('Delete'), findsNWidgets(4));
  });

  testWidgets('a project lists only its own, and Delete asks before it removes', (tester) async {
    final store = await installFakes();
    await show(tester, section(store.hosts.first, folder: '~/code/app'), size: const Size(390, 1400));
    expect(find.text('Schedules · 3'), findsOneWidget);
    expect(find.text('Elsewhere'), findsNothing);
    await tester.tap(find.text('Delete').first);
    await tester.pumpAndSettle();
    expect(find.text('Delete this schedule?'), findsOneWidget);
    expect(commands.where((c) => c.contains('rm -f')), isEmpty);
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(commands.where((c) => c.contains('rm -f') && c.contains('dev.pocketrig.schedule.a.plist')), hasLength(1));
  });

  testWidgets('New schedule fills in the computer and project, and writes it there', (tester) async {
    final store = await installFakes();
    await show(tester, section(store.hosts.first, folder: '~/code/app'), size: const Size(390, 1400));
    await tester.tap(find.text('New schedule'));
    await tester.pumpAndSettle();
    expect(find.text('~/code/app'), findsWidgets);
    expect(find.textContaining('Codex does not send'), findsNothing);
    await tester.tap(find.text('Codex'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Codex does not send a phone alert'), findsOneWidget);
    // No task yet: nothing to add.
    final add = find.widgetWithText(FilledButton, 'Add schedule');
    expect(tester.widget<FilledButton>(add).onPressed, isNull);
    await tester.enterText(find.byType(TextField).first, 'Run the suite');
    await tester.tap(find.text('Mo'));
    await tester.pump();
    await tester.ensureVisible(add);
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(find.text('New schedule'), findsOneWidget, reason: 'the form closed, the link is left');
    final written = inputs.single;
    expect(written, contains('Run the suite'));
    expect(commands.where((c) => c.contains('Run the suite')), isEmpty);
    expect(written, contains('"agent":"codex"'));
    expect(written, contains('"days":[1]'));
    expect(commands.where((c) => c.contains('launchctl bootstrap')), hasLength(1));
  });

  testWidgets('from a computer\'s page no folder is filled in: it has to be chosen', (tester) async {
    final store = await installFakes();
    await show(tester, section(store.hosts.first), size: const Size(390, 1400));
    await fleet.feedFor(store.hosts.first).refresh();
    await tester.tap(find.text('New schedule'));
    await tester.pumpAndSettle();
    expect(find.text('Choose a folder'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'Run the suite');
    await tester.pump();
    final add = find.widgetWithText(FilledButton, 'Add schedule');
    expect(tester.widget<FilledButton>(add).onPressed, isNull);
    await tester.tap(find.text('Choose a folder'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('~/code/app').last);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(add).onPressed, isNotNull);
  });

  testWidgets('a folder macOS guards says what to do on the form and on the row, with and without the helper', (tester) async {
    const without = 'macOS blocks scheduled runs in Documents, and this version has no helper for that yet. '
        'Move the project, or update PocketRig and save this again.';
    const withIt = 'Needs your OK for Documents once: press Run now while at that Mac and click Allow.';
    addTearDown(() => loadSchedulerHelper = bundledSchedulerHelper);
    final store = await installFakes();
    final host = store.hosts.first;
    String listed(String? last) => 'pr-now 2026-12-10T13:45 +0100 CET\npr-home /Users/me\n'
        '${entry('x', 'In documents', folder: '/Users/me/Documents/app', last: last)}${entry('y', 'In code')}pr-done\n';
    for (final (helper, note) in [(false, without), (true, withIt)]) {
      // Faked both ways: the app now bundles the real helper (44e1d89), so 'without' must say there is none.
      loadSchedulerHelper = helper ? () async => Uint8List(1) : () async => null;
      await show(tester, section(host, folder: '~/code/app'), size: const Size(390, 1400));
      expect(find.textContaining('in Documents'), findsNothing);
      await tester.tap(find.text('New schedule'));
      await tester.pumpAndSettle();
      expect(find.textContaining('for Documents'), findsNothing);
      await tester.pumpWidget(const SizedBox());

      await tester.pumpWidget(MaterialApp(
          home: phone(store, Scaffold(body: ScheduleForm(hosts: [host], host: host, folder: '~/Documents/app', zone: 'CET')))));
      await tester.pumpAndSettle();
      expect(find.text(note), findsOneWidget, reason: 'helper $helper');
      await tester.pumpWidget(const SizedBox());

      await show(tester, section(host), size: const Size(390, 1600), listed: listed(null));
      expect(find.text(note), findsOneWidget, reason: 'row, helper $helper');
      await tester.pumpWidget(const SizedBox());
      // One that started has its OK; a failed one says what to do itself.
      for (final last in ['Started', 'Failed: macOS needs your OK for ~/Documents/app.']) {
        await show(tester, section(host), size: const Size(390, 1600), listed: listed(last));
        expect(find.text(note), findsNothing, reason: last);
        await tester.pumpWidget(const SizedBox());
      }
    }
  });

  testWidgets('on a phone a failure gets its own full-width lines under Last run', (tester) async {
    final store = await installFakes();
    const why = 'Failed: macOS needs your OK for ~/Documents/app. Press Run now while at that Mac and click Allow.';
    for (final size in const [Size(320, 1600), Size(1000, 1400)]) {
      await show(tester, section(store.hosts.first), size: size, listed: 'pr-now 2026-12-10T13:45 +0100 CET\npr-home /Users/me\n'
          '${entry('x', 'In documents', folder: '/Users/me/Documents/app', last: why)}pr-done\n');
      final label = tester.getTopLeft(find.text('Last run')), value = tester.getTopLeft(find.textContaining('needs your OK'));
      expect(value.dx == label.dx, size.width < 600, reason: '$size');
      expect(value.dy > label.dy, size.width < 600, reason: '$size');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('Cancel and Add stay on screen under the fields, and a narrow phone keeps the week on one line', (tester) async {
    final store = await installFakes();
    final host = store.hosts.first;
    for (final size in const [Size(320, 568), Size(390, 700)]) {
      await show(tester, Scaffold(body: ScheduleForm(hosts: [host], host: host, folder: '~/code/app', zone: 'CET')), size: size);
      final add = tester.getRect(find.widgetWithText(FilledButton, 'Add schedule'));
      expect(add.bottom, lessThanOrEqualTo(size.height), reason: '$size');
      await tester.ensureVisible(find.text('Su'));
      await tester.pumpAndSettle();
      final week = {for (final d in ['Mo', 'Th', 'Su']) tester.getCenter(find.text(d)).dy};
      expect(week, hasLength(1), reason: '$size');
      final every = tester.getCenter(find.text('Every')).dy;
      expect(every == week.single, size.width > 360, reason: '$size');
      expect(tester.getRect(find.widgetWithText(FilledButton, 'Add schedule')), add, reason: 'did not scroll with the fields');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('on the Mac no sidebar row is lit while a computer\'s Schedules page is open', (tester) async {
    final store = await installFakes();
    SshExec.debugConnect = (h) async => SshExec.fake((c) async => c.contains('pr-json') ? list : await fakeShell(c));
    addTearDown(() => SshExec.debugConnect = null);
    await pumpDesktop(tester, store);
    await tester.pumpAndSettle();
    List<String> lit() => [for (final r in tester.widgetList<NavRow>(find.byType(NavRow))) if (r.selected) r.label];
    await tester.tap(find.text('Needs you').first);
    await tester.pumpAndSettle();
    expect(lit(), ['Needs you']);
    unawaited(showHostActions(tester.element(find.byType(AppShell)), store.hosts.first));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Schedules'));
    await tester.pumpAndSettle();
    expect(find.text('Schedules · 4'), findsOneWidget);
    expect(lit(), isEmpty);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.drag(find.descendant(of: find.byKey(const ValueKey('sidebar')), matching: find.byType(ListView)).first, const Offset(0, 3000));
    await tester.pumpAndSettle(); // back at the top of the sidebar: its first rows are built again
    expect(lit(), ['Needs you']);
    isDesktop = false;
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('the project page has a Schedules view, and a computer\'s menu opens its page', (tester) async {
    final store = await installFakes();
    await show(tester, const ProjectScreen(path: '/Users/me/code/app', tab: 5));
    expect(find.text('Schedules'), findsOneWidget);
    expect(find.text('Schedules · 3'), findsOneWidget);

    await show(
        tester,
        Scaffold(
            body: Builder(
                builder: (context) =>
                    TextButton(onPressed: () => showHostActions(context, store.hosts.first), child: const Text('open')))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Schedules'));
    await tester.pumpAndSettle();
    expect(find.text('macOS · CET (UTC+1)'), findsOneWidget);
    expect(find.text('Schedules · 4'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });
}
