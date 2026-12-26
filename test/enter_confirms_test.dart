import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/ui/kit.dart';
import 'package:pocket_rig/ui/registry_hosts_screen.dart';
import 'package:pocket_rig/ui/send_guard.dart';
import 'package:pocket_rig/ui/stop_rig.dart';
import 'package:pocket_rig/ui/theme.dart' show kDialogNarrow, kDialogWidth;

import 'golden/fixtures.dart';

/// Opens [ask] from a button, so it has a context and a navigator; [result] holds what it returned.
class _Result<T> {
  T? value;
  bool done = false;
}

void main() {
  Future<_Result<T>> open<T>(WidgetTester tester, Future<T> Function(BuildContext) ask, {bool desktop = true, bool settle = true}) async {
    isDesktop = desktop;
    addTearDown(() => isDesktop = false);
    final r = _Result<T>();
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () => ask(context).then((v) {
                          r.value = v;
                          r.done = true;
                        }),
                    child: const Text('open'))))));
    await tester.tap(find.text('open'));
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump(); // the sheet has just been added
      await tester.pump(const Duration(milliseconds: 100));
    }
    return r;
  }

  Future<void> enter(WidgetTester tester) async {
    await tester.pump(EnterConfirms.enterDelay); // a sheet takes no Enter in its first moments
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
  }

  group('the shared confirm', () {
    Future<bool> ask(BuildContext c) => confirmSheet(c, title: 'Delete it?', action: 'Delete');

    testWidgets('Enter confirms it', (tester) async {
      final r = await open(tester, ask);
      await enter(tester);
      expect(r.value, isTrue);
    });

    testWidgets('Escape cancels it', (tester) async {
      final r = await open(tester, ask);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(r.done, isTrue);
      expect(r.value, isFalse);
    });

    testWidgets('an Enter typed ahead for something else, as the sheet arrives, does not confirm it', (tester) async {
      final r = await open(tester, ask, settle: false); // it has only just appeared
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(r.done, isFalse, reason: 'the first moments take no Enter');
      await enter(tester);
      expect(r.value, isTrue, reason: 'a press after that confirms');
    });

    testWidgets('a held Enter (key repeats) that opened it does not confirm it; a fresh press does', (tester) async {
      final r = await open(tester, ask);
      await tester.pump(EnterConfirms.enterDelay);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(r.done, isTrue, reason: 'the first Down is a press: confirms');
      // Repeats alone (the opening press's own) never confirm.
      final again = await open(tester, ask);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(again.done, isFalse);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    });

    testWidgets('a sheet that only tells closes on Enter', (tester) async {
      final r = await open(tester, (c) => confirmSheet(c, title: 'Couldn\'t start it', cancel: 'Close'));
      await enter(tester);
      expect(r.done, isTrue);
      expect(r.value, isFalse);
    });

    testWidgets('a text field in it keeps its Enter: the sheet is not confirmed from the field', (tester) async {
      final r = await open(tester, (c) => confirmSheet(c, title: 'Delete it?', action: 'Delete', extra: (_, __) => const TextField()));
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      await enter(tester);
      expect(r.done, isFalse);
    });

    testWidgets('the phone is unchanged: Enter does nothing', (tester) async {
      final r = await open(tester, ask, desktop: false);
      await enter(tester);
      expect(r.done, isFalse);
    });
  });

  group('on the Mac a confirm and an input open as a centred dialog, not a bottom sheet', () {
    testWidgets('confirm: a dialog 480 wide with no drag handle; the barrier is Cancel; Enter after the guard and the buttons answer',
        (tester) async {
      final r = await open(tester, (c) => confirmSheet(c, title: 'Delete it?', action: 'Delete'));
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(tester.getSize(find.descendant(of: find.byType(Dialog), matching: find.byType(Material)).first).width, kDialogNarrow);
      await tester.tapAt(const Offset(5, 5)); // the barrier
      await tester.pumpAndSettle();
      expect(r.value, isFalse, reason: 'dismissing is Cancel');

      final ok = await open(tester, (c) => confirmSheet(c, title: 'Delete it?', action: 'Delete'));
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(ok.value, isTrue);

      final no = await open(tester, (c) => confirmSheet(c, title: 'Delete it?', action: 'Delete'));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(no.value, isFalse);
    });

    testWidgets('input: a dialog; Save returns the text, Escape and the barrier return nothing', (tester) async {
      final r = await open(tester, (c) => inputSheet(c, title: 'Rename', initial: 'old'));
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(tester.getSize(find.descendant(of: find.byType(Dialog), matching: find.byType(Material)).first).width, kDialogWidth);
      await tester.enterText(find.byType(TextField), 'new');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(r.value, 'new');

      final esc = await open(tester, (c) => inputSheet(c, title: 'Rename', initial: 'old'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(esc.done, isTrue);
      expect(esc.value, isNull);

      final bar = await open(tester, (c) => inputSheet(c, title: 'Rename', initial: 'old'));
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(bar.value, isNull);
    });

    testWidgets('the send guard: a dialog on the Mac; the barrier is Cancel (it never sends), Send anyway sends, Enter takes the filled choice',
        (tester) async {
      final seat = seatFromFixture('r-conveyor', 'lead');
      final no = await open(tester, (c) => askBeforeSending(c, homelab, seat));
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(no.value, SendGuard.cancel, reason: 'dismissing never sends');

      final send = await open(tester, (c) => askBeforeSending(c, homelab, seat));
      await tester.tap(find.text('Send anyway'));
      await tester.pumpAndSettle();
      expect(send.value, SendGuard.send);

      final enterIt = await open(tester, (c) => askBeforeSending(c, homelab, seat));
      await enter(tester);
      expect(enterIt.value, SendGuard.answer, reason: 'Enter takes the filled choice, which never sends');
    });

    testWidgets('the phone keeps the sheet', (tester) async {
      await open(tester, (c) => confirmSheet(c, title: 'Delete it?', action: 'Delete'), desktop: false);
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
    });
  });

  testWidgets('Stop rig: Enter stops (with the snapshot as ticked), Escape cancels', (tester) async {
    final rig = rigFromFixture('r-conveyor');
    final go = await open(tester, (c) => confirmStopRig(c, rig));
    await enter(tester);
    expect(go.value, isTrue, reason: 'the snapshot is on by default');
    final no = await open(tester, (c) => confirmStopRig(c, rig));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(no.done, isTrue);
    expect(no.value, isNull);
  });

  testWidgets('Before sending into an open question: Enter takes the filled choice (it never sends), Escape cancels', (tester) async {
    // The lead has a permission open (the daemon says it needs a person): the guard's sheet shows.
    final seat = seatFromFixture('r-conveyor', 'lead');
    final go = await open(tester, (c) => askBeforeSending(c, homelab, seat, inChat: true));
    await enter(tester);
    expect(go.value, SendGuard.cancel);
    final no = await open(tester, (c) => askBeforeSending(c, homelab, seat));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(no.value, SendGuard.cancel);
  });

  group('the host registry\'s dialogs', () {
    final host = Host(id: 'h-enter', name: 'homelab', address: 'homelab', sshUser: 'me', privateKeyPem: 'k');

    Future<void> screen(WidgetTester tester) async {
      isDesktop = true;
      addTearDown(() => isDesktop = false);
      SshExec.debugConnect = (_) async => SshExec.fake((cmd) async => cmd.contains('list') ? '[]\npocketrig-host-ok\n' : 'pocketrig-host-ok\n');
      addTearDown(() => SshExec.debugConnect = null);
      await tester.pumpWidget(MaterialApp(home: RegistryHostsScreen(host: host)));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets('Enter in the Add form submits only when the id is filled', (tester) async {
      await screen(tester);
      await tester.tap(find.widgetWithText(OutlinedButton, '+ Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextField, 'Id'));
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Add a computer'), findsOneWidget, reason: 'no id: Enter does nothing');
      await tester.enterText(find.widgetWithText(TextField, 'Id'), 'studio');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Add a computer'), findsNothing, reason: 'with an id: Enter is Add');
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('Escape cancels the Add form', (tester) async {
      await screen(tester);
      await tester.tap(find.widgetWithText(OutlinedButton, '+ Add'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Add a computer'), findsNothing);
      await tester.pump(const Duration(seconds: 10));
    });
  });
}
