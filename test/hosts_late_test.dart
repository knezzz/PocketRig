import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart';
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/ui/desktop_shell.dart';
import 'package:pocket_rig/ui/hosts_screen.dart' show HostsScreen;
import 'package:pocket_rig/ui/recent_screen.dart';
import 'package:pocket_rig/ui/theme.dart';

import 'golden/fixtures.dart';

/// A keychain whose reads fail with [failWith] while it is set; counts the reads.
class _Keychain extends Fake implements FlutterSecureStorage {
  _Keychain(this.data);
  final Map<String, String> data;
  Object? failWith;
  int reads = 0;

  @override
  Future<String?> read({required String key, IOSOptions? iOptions, AndroidOptions? aOptions, LinuxOptions? lOptions, WebOptions? webOptions, MacOsOptions? mOptions, WindowsOptions? wOptions}) async {
    reads++;
    if (failWith != null) throw failWith!;
    return data[key];
  }

  @override
  Future<void> write({required String key, required String? value, IOSOptions? iOptions, AndroidOptions? aOptions, LinuxOptions? lOptions, WebOptions? webOptions, MacOsOptions? mOptions, WindowsOptions? wOptions}) async => data[key] = value!;
}

Future<void> _pumpPhone(WidgetTester tester, HostStore store) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(AppScope(store: store, child: MaterialApp(theme: buildTheme(Tokens.light, Brightness.light), home: const AppShell())));
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('computers that arrive after the shell opened its first-run Settings take the panel to the Needs-you page', (tester) async {
    await installFakes();
    final kc = _Keychain({'pocketrig.hosts.v1': jsonEncode([macbook.toJson()])})..failWith = PlatformException(code: 'x', details: -25308);
    final store = HostStore(storage: kc);
    await tester.runAsync(store.load);
    await _pumpPhone(tester, store);
    expect(find.byType(HostsScreen), findsOneWidget, reason: 'nothing to show until the computers are read');
    expect(tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex, 3, reason: 'Settings');

    kc.failWith = null; // unlocked: the retry reads them
    await tester.runAsync(store.reloadIfNeeded);
    await tester.pump(const Duration(seconds: 1)); // the panel moves after this frame
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(store.hosts.map((h) => h.name), ['macbook']);
    expect(find.byType(RecentScreen), findsOneWidget, reason: 'the panel is not left on first-run Settings once the computers exist');
    expect(find.byType(HostsScreen), findsNothing);
    expect(tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex, 1, reason: 'the bar follows: Needs you, not Settings');
    await tester.pumpWidget(const SizedBox());
    store.dispose();
  });

  testWidgets('a denied or damaged read says so with one Try again, which reads once and shows the computers when it works', (tester) async {
    await installFakes();
    final kc = _Keychain({'pocketrig.hosts.v1': jsonEncode([macbook.toJson()])})..failWith = PlatformException(code: 'x', details: -128);
    final store = HostStore(storage: kc);
    await tester.runAsync(store.load);
    await _pumpPhone(tester, store);
    expect(find.byKey(const ValueKey('hosts-unread')), findsOneWidget);
    expect(find.textContaining("Couldn't read your saved computers"), findsOneWidget);

    final before = kc.reads;
    await tester.runAsync(() async {
      await tester.tap(find.text('Try again'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(kc.reads - before, 1, reason: 'one load, which stops at its first refused read; no loop');
    expect(find.byKey(const ValueKey('hosts-unread')), findsOneWidget);

    kc.failWith = null;
    await tester.runAsync(() async {
      await tester.tap(find.text('Try again'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('hosts-unread')), findsNothing);
    expect(store.hosts.map((h) => h.name), ["macbook"]);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
  });
}
