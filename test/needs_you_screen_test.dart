import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/models.dart' show LooseAgent, Seat;
import 'package:pocket_rig/ui/blast_radius.dart' show BlastRadius;
import 'package:pocket_rig/ui/inbox/answering.dart' show PendingAsk;
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/ui/common.dart' show ToastKind, toastKindOf;
import 'package:pocket_rig/ui/link_button.dart';
import 'package:pocket_rig/ui/desktop_shell.dart';
import 'package:pocket_rig/ui/inbox/needs_you_card.dart';
import 'package:pocket_rig/ui/permission_card.dart';
import 'package:pocket_rig/ui/recent_screen.dart';

import 'fake_dialog.dart';
import 'golden/fixtures.dart';

Future<void> _pump(WidgetTester tester, Size size, Widget Function() screen, {void Function()? after}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final store = await installFakes();
  after?.call();
  await tester.pumpWidget(MaterialApp(home: phone(store, screen())));
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _end(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  for (final size in const [Size(390, 2400), Size(1280, 2400)]) {
    testWidgets('${size.width.toInt()} wide: one column of open cards using the width (at most 720), one filled button each, Open agent',
        (tester) async {
      await _pump(tester, size, () => const RecentScreen(visible: false));
      final cards = find.byType(RequestCard);
      expect(cards.evaluate().length, greaterThan(1));
      for (var i = 0; i < cards.evaluate().length; i++) {
        final r = tester.getRect(cards.at(i));
        final pad = isDesktop ? 20.0 : 16.0;
        expect([r.left, r.right], [pad, (size.width < 720 ? size.width : 720) - pad], reason: 'the card takes the column (at most 720, left-aligned), the margin from its edges');
        expect(find.descendant(of: cards.at(i), matching: find.byType(FilledButton)).evaluate().length, lessThanOrEqualTo(1));
      }
      expect(find.text('Allow once'), findsWidgets);
      expect(find.text('Open agent'), findsWidgets);
      expect(find.text('Recent output'), findsNothing);
      expect(find.byIcon(Icons.expand_more), findsNothing, reason: 'nothing folds');
      await _end(tester);
    });
  }

  test('an answer that may not have landed is reported as a problem, never with the success tick', () {
    expect(toastKindOf('Not confirmed: No confirmation from homelab; it may have arrived.'), ToastKind.problem);
  });

  testWidgets('every Open agent is the one link style, on permission and question cards alike', (tester) async {
    await _pump(tester, const Size(390, 2400), () => const RecentScreen(visible: false));
    final all = find.text('Open agent');
    expect(all.evaluate().length, greaterThan(1));
    expect(find.ancestor(of: all, matching: find.byType(LinkButton)).evaluate().length, all.evaluate().length);
    await _end(tester);
  });

  testWidgets('the app opens on Needs you', (tester) async {
    await _pump(tester, const Size(390, 844), () => const AppShell());
    expect(find.byType(RecentScreen), findsOneWidget);
    expect(find.byType(NeedsYouCard), findsWidgets);
    await _end(tester);
  });

  testWidgets('nothing waiting reads "Nothing needs you"', (tester) async {
    await _pump(tester, const Size(390, 844), () => const RecentScreen(visible: false), after: () {
      OpenRigClient.factory = (h) => OpenRigClient(h,
          eventSource: ({rigId, replay, lastEventId}) => const Stream.empty(),
          httpClient: MockClient((req) async => http.Response(jsonEncode([]), 200)));
      SshExec.debugConnect = (h) async => SshExec.fake((cmd) async => '');
    });
    expect(find.text('Nothing needs you'), findsOneWidget);
    expect(find.byType(RequestCard), findsNothing);
    await _end(tester);
  });

  testWidgets('a computer that does not answer is named, with Retry, not reported as nothing waiting', (tester) async {
    await _pump(tester, const Size(390, 844), () => const RecentScreen(visible: false), after: () {
      OpenRigClient.factory = (h) => OpenRigClient(h,
          eventSource: ({rigId, replay, lastEventId}) => const Stream.empty(),
          httpClient: MockClient((req) async => throw http.ClientException('Connection refused')));
      SshExec.debugConnect = (h) async => throw Exception('offline');
    });
    expect(find.textContaining('is offline'), findsWidgets);
    expect(find.widgetWithText(TextButton, 'Retry'), findsWidgets);
    await _end(tester);
  });

  /// Needs you where every keypress gets [reply] from the host; returns the presses so far.
  Future<int Function()> pumpKeys(WidgetTester tester, String reply) async {
    var presses = 0;
    await _pump(tester, const Size(390, 2400), () => const RecentScreen(visible: false), after: () {
      final shell = SshExec.debugConnect!;
      SshExec.debugConnect = (h) async => SshExec.fake((cmd) async {
            if (cmd.contains('send-keys')) {
              presses++;
              return reply;
            }
            if (isAnswerLook(cmd)) return bashDialogLook('npm run test:integration');
            return (await shell(h)).run(cmd);
          });
    });
    await tester.tap(find.text('Allow once').first);
    await _settle(tester);
    return () => presses;
  }

  testWidgets('an answer that did not go out stays on the card with Retry, which sends it again', (tester) async {
    final presses = await pumpKeys(tester, "can't find session\n");
    expect(find.text('Not sent'), findsOneWidget);
    expect(presses(), 1);
    await tester.tap(find.descendant(of: find.byType(NotSent), matching: find.text('Retry')));
    await _settle(tester);
    expect(presses(), 2, reason: 'the same answer, sent again');
    await _end(tester);
  });

  testWidgets('outside a team: a second identical ask does not inherit the first one\'s Retry', (tester) async {
    final store = await installFakes();
    SshExec.debugConnect = (h) async => SshExec.fake((cmd) async => "can't find session\n");
    Widget card(DateTime since) {
      final a = LooseAgent(id: 'x', tmuxSession: 'x', waiting: true, waitingKind: 'permission', tool: 'Bash', detail: 'ls', since: since);
      return MaterialApp(
          home: phone(
              store,
              Scaffold(
                  body: NeedsYouCard(
                      key: const ValueKey('x'), host: homelab, seat: a.toSeat(), loose: a, where: 'homelab', age: since))));
    }

    await tester.pumpWidget(card(DateTime(2026, 12, 8, 10)));
    await tester.tap(find.text('Allow once'));
    await _settle(tester);
    expect(find.byType(NotSent), findsOneWidget);
    await tester.pumpWidget(card(DateTime(2026, 12, 8, 11)));
    await tester.pump();
    expect(find.byType(NotSent), findsNothing);
    expect(find.text('Allow once'), findsOneWidget);
    await _end(tester);
  });

  testWidgets('Needs you: a risky command carries a collapsed Blast radius row, a safe one none', (tester) async {
    final store = await installFakes();
    Widget card(String command) {
      final a = LooseAgent(id: 'x', tmuxSession: 'x', waiting: true, waitingKind: 'permission', tool: 'Bash', detail: command, cwd: '/w/app', since: DateTime(2026, 12, 8));
      return MaterialApp(home: phone(store, Scaffold(body: NeedsYouCard(host: homelab, seat: a.toSeat(), loose: a, where: 'homelab', age: DateTime(2026, 12, 8)))));
    }

    await tester.pumpWidget(card('rm -rf build'));
    expect(find.text('Blast radius'), findsOneWidget);
    expect(find.text('Measuring…'), findsNothing, reason: 'collapsed');
    expect(find.text('Allow once'), findsOneWidget, reason: 'the answers are there at once');
    await tester.pumpWidget(card('ls'));
    expect(find.text('Blast radius'), findsNothing);
    await _end(tester);
  });

  testWidgets('a seat the daemon says only "dialog owns input" for: the title says it waits, the card says nothing more, no internal reason', (tester) async {
    final store = await installFakes();
    final seat = Seat(rigId: 'r', logicalId: 'lead', sessionName: 'lead@r', needsInput: true, needsInputReason: 'dialog owns input');
    await tester.pumpWidget(MaterialApp(home: phone(store, Scaffold(body: NeedsYouCard(host: homelab, seat: seat, where: 'homelab', age: DateTime(2026, 12, 8))))));
    expect(find.textContaining('is waiting for you'), findsOneWidget);
    expect(find.textContaining('dialog owns input'), findsNothing);
    expect(find.textContaining('Waiting for your input'), findsNothing);
    expect(find.text('Allow once'), findsNothing, reason: 'no Allow keys for a dialog nobody has read');
    await _end(tester);
  });

  testWidgets('Needs you measures in the folder the log last saw; a seat with none known gets no launch folder', (tester) async {
    final store = await installFakes();
    Widget card({PendingAsk? pending}) {
      final seat = Seat(rigId: 'r', logicalId: 'lead', sessionName: 'lead@r', needsInput: true, needsInputReason: 'Bash: rm -rf build', cwd: '/launch/dir');
      return MaterialApp(home: phone(store, Scaffold(body: NeedsYouCard(host: homelab, seat: seat, pending: pending, where: 'homelab', age: DateTime(2026, 12, 8)))));
    }

    await tester.pumpWidget(card(pending: PendingAsk(cwd: '/launch/dir/packages/web')));
    expect(tester.widget<BlastRadius>(find.byType(BlastRadius)).cwd, '/launch/dir/packages/web');
    await tester.pumpWidget(card());
    expect(tester.widget<BlastRadius>(find.byType(BlastRadius)).cwd, isNull, reason: 'the launch folder is not where the agent is');
    await tester.tap(find.text('Blast radius'));
    await tester.pump();
    expect(find.textContaining('current folder isn\'t known here'), findsOneWidget);
    expect(PendingAsk.fromLines(['{"type":"assistant","uuid":"a","cwd":"/w/x","message":{"id":"m","content":[]}}'])!.cwd, '/w/x');
    await _end(tester);
  });

  testWidgets('an answer that may have arrived offers no second send', (tester) async {
    await pumpKeys(tester, 'POCKETRIG_READY\n');
    expect(find.text('May have arrived: open the agent to check.'), findsOneWidget);
    expect(find.text('Not sent'), findsNothing);
    final first = find.byType(RequestCard).first;
    expect(find.descendant(of: first, matching: find.text('Allow once')), findsNothing);
    expect(find.descendant(of: first, matching: find.text('Open agent')), findsOneWidget);
    await _end(tester);
  });
}
