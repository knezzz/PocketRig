import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/data/accounts.dart';
import 'package:pocket_rig/data/host_store.dart' show HostStore, isDesktop;
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/ui/account_lines.dart';
import 'package:pocket_rig/ui/desktop_shell.dart' show AppShell;
import 'package:pocket_rig/ui/hosts_screen.dart';
import 'package:pocket_rig/ui/rigs_home.dart';
import 'package:pocket_rig/ui/usage_strip.dart' show HostUsageLine, debugUsageClock;

import 'golden/fixtures.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<void> _end(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

void _size(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// The fixtures' macbook is offline: here it answers the usage endpoints, signed in as homelab is.
Future<HostStore> _bothAnswer() async {
  final store = await installFakes();
  OpenRigClient.factory = (h) => OpenRigClient(h,
      httpClient: MockClient((req) => fakeDaemon(req.url.path.startsWith('/api/provider') ? homelab : h).get(req.url)),
      eventSource: ({rigId, replay, lastEventId}) => const Stream.empty());
  return store;
}

void main() {
  testWidgets('the phone home lists each computer\'s account under its heading, with the two bars', (tester) async {
    _size(tester, const Size(390, 1600));
    final store = await _bothAnswer();
    await tester.pumpWidget(MaterialApp(home: phone(store, const RigsHome())));
    await _settle(tester);
    expect(find.byType(AccountEntry), findsNWidgets(2), reason: 'one under each computer');
    expect(find.descendant(of: find.byType(AccountEntry).first, matching: find.byType(HostUsageLine)), findsOneWidget);
    expect(find.text('@example.com'), findsNWidgets(2), reason: 'the domain is its own text, so it is never cut');
    await _end(tester);
  });

  testWidgets('the Mac sidebar: under each computer with several, above Settings with one', (tester) async {
    _size(tester, const Size(1280, 1400));
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    final store = await _bothAnswer();
    final sidebar = find.byKey(const ValueKey('sidebar'));
    await tester.pumpWidget(AppScope(store: store, child: MaterialApp(home: AppShell(key: UniqueKey()))));
    await _settle(tester);
    final entries = find.descendant(of: sidebar, matching: find.byType(AccountEntry));
    expect(entries, findsNWidgets(store.hosts.length), reason: 'one under each computer (this Mac is one too)');
    double y(Finder f) => tester.getTopLeft(f).dy;
    final names = [for (final h in store.hosts) y(find.descendant(of: sidebar, matching: find.text(h.name)))]..sort();
    for (final (i, top) in names.indexed) {
      expect(y(entries.at(i)), greaterThan(top), reason: 'under its heading');
      if (i + 1 < names.length) expect(y(entries.at(i)), lessThan(names[i + 1]));
    }
    await _end(tester);

    // One computer: a phone-sized store on a wide window has no 'This Mac' added.
    isDesktop = false;
    await store.remove(macbook.id);
    await store.remove('local');
    await tester.pumpWidget(AppScope(store: store, child: MaterialApp(home: AppShell(key: UniqueKey()))));
    await _settle(tester);
    expect(entries, findsOneWidget);
    expect(y(entries), greaterThan(y(find.byTooltip('Computers and settings')) - 120), reason: 'at the foot of the sidebar');
    await _end(tester);
  });

  testWidgets('Settings, Usage: one block per account with its computers and reset times', (tester) async {
    _size(tester, const Size(390, 2400));
    final store = await _bothAnswer();
    await tester.pumpWidget(MaterialApp(home: phone(store, const HostsScreen())));
    await _settle(tester);
    expect(find.text('Claude, on homelab and macbook'), findsOneWidget);
    expect(find.text('resets in 2h 00m'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'5h 71%, 11% ahead of pace, resets in 2h 00m')), findsOneWidget, reason: 'Settings: said in words');

    final r = accountsNow.value[homelab.id]!.single;
    accountsNow.value = {macbook.id: [r.withWindows(const [], offline: true)]};
    await tester.pump();
    expect(find.text('Claude, on macbook'), findsOneWidget);
    expect(find.text('No reading while it is offline'), findsOneWidget);
    await _end(tester);
  });

  testWidgets('accounts are read for a screen in view, not one another route covers', (tester) async {
    final store = await installFakes();
    var posts = 0;
    OpenRigClient.factory = (h) => OpenRigClient(h, httpClient: MockClient((req) async {
          if (req.method == 'POST') posts++;
          return http.Response(jsonEncode({'usage': const []}), 200);
        }));
    await tester.pumpWidget(MaterialApp(home: phone(store, const AccountsWatch(child: SizedBox()))));
    await tester.pump(const Duration(milliseconds: 100));
    final opened = posts;
    expect(opened, greaterThan(0));
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(minutes: 11));
    expect(posts, opened, reason: 'covered: nothing is read');
    nav.pop();
    await tester.pumpAndSettle();
    expect(posts, greaterThan(opened), reason: 'back in view: read again');
    await _end(tester);
  });

  testWidgets('Details names the account with its windows, for the agent\'s AI only', (tester) async {
    final store = await installFakes();
    await tester.pumpWidget(MaterialApp(
        home: phone(store, const Scaffold(body: Column(children: [AccountRow('claude-code'), AccountRow('codex')])))));
    await _settle(tester);
    expect(find.text('Account'), findsOneWidget, reason: 'homelab has no Codex reading');
    expect(find.text('@example.com'), findsOneWidget);
    expect(find.byType(HostUsageLine), findsNWidgets(2));
    expect(find.bySemanticsLabel(RegExp(r'5h 71%, 11% ahead of pace, resets in 2h 00m')), findsOneWidget, reason: 'Details too');
    await _end(tester);
  });

  testWidgets('a wide window has Settings, Usage too, under the computers', (tester) async {
    _size(tester, const Size(1200, 1400));
    final store = await _bothAnswer();
    await tester.pumpWidget(MaterialApp(home: phone(store, const HostsScreen(), width: 1200, height: 1400)));
    await _settle(tester);
    expect(find.text('Claude, on homelab and macbook'), findsOneWidget);
    await _end(tester);
  });

  test('the demo, on the real clock, still reads an account from the fake daemon', () async {
    await installFakes();
    debugUsageClock = null;
    await accountsNow.fetch([homelab]);
    expect(accountsNow.value[homelab.id]!.single.email, 'sam@example.com');
  });

  testWidgets('a long account name is cut with no gap before its domain', (tester) async {
    // Test font: every glyph is 10 wide. 175 less the 60 of '@ex.io' leaves 115, of which the cut name fills 110.
    await tester.pumpWidget(const MaterialApp(
        home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: 175, child: AccountName('alexandra.longname@ex.io', style: TextStyle(fontSize: 10, letterSpacing: 0, fontFamily: 'FlutterTest'))))));
    expect(tester.getTopLeft(find.text('@ex.io')).dx, 110);
  });
}
