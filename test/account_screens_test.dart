import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/data/accounts.dart';
import 'package:pocket_rig/data/host_store.dart' show HostStore;
import 'package:pocket_rig/ui/account_lines.dart';
import 'package:pocket_rig/ui/usage_screen.dart' show UsageCard, UsageScreen;
import 'package:pocket_rig/ui/usage_strip.dart' show HostUsageLine;
import 'package:pocket_rig/ui/common.dart' show debugClock;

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
  testWidgets('Usage: a card per account with its computers, both windows and when they reset; offline says so', (tester) async {
    _size(tester, const Size(390, 2400));
    final store = await _bothAnswer();
    await tester.pumpWidget(MaterialApp(home: phone(store, const UsageScreen())));
    await _settle(tester);
    expect(find.text('Used on homelab and macbook'), findsOneWidget);
    expect(find.text('71% used'), findsOneWidget);
    expect(find.text('Running low'), findsOneWidget, reason: 'the pill says it in words, 60 and up');
    expect(find.text('5-hour limit'), findsOneWidget);
    expect(find.text('Weekly limit'), findsOneWidget);
    expect(find.textContaining('Resets in 2 h'), findsOneWidget);
    expect(find.text('Which account each computer uses'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'5-hour limit, 71% used, Resets in 2 h')), findsOneWidget, reason: 'said in words');

    final r = accountsNow.value[homelab.id]!.single;
    accountsNow.value = {macbook.id: [r.withWindows(const [], offline: true)]};
    await tester.pump();
    expect(find.text('Used on macbook'), findsOneWidget);
    expect(find.text('No reading while it is offline'), findsOneWidget);
    await _end(tester);
  });

  testWidgets('the Usage card shows the account closest to its limit and opens the page', (tester) async {
    _size(tester, const Size(390, 900));
    final store = await _bothAnswer();
    var taps = 0;
    await tester.pumpWidget(MaterialApp(home: phone(store, Scaffold(body: UsageCard(onTap: () => taps++)))));
    await _settle(tester);
    expect(find.text('71%'), findsOneWidget);
    expect(find.textContaining('Claude 5-hour limit · resets in 2h'), findsOneWidget);
    await tester.tap(find.text('Usage'));
    expect(taps, 1);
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

  testWidgets('a wide window lays the account cards side by side', (tester) async {
    _size(tester, const Size(1200, 1400));
    final store = await _bothAnswer();
    await tester.pumpWidget(MaterialApp(home: phone(store, const UsageScreen(), width: 1200, height: 1400)));
    await _settle(tester);
    expect(find.text('Used on homelab and macbook'), findsOneWidget);
    await _end(tester);
  });

  testWidgets('at 800 wide an account card is at least 360 wide, not a third of the window', (tester) async {
    _size(tester, const Size(800, 1000));
    final store = await _bothAnswer();
    await tester.pumpWidget(MaterialApp(home: phone(store, const UsageScreen(embedded: true), width: 800, height: 1000)));
    await _settle(tester);
    final card = find.ancestor(of: find.byType(AccountName).first, matching: find.byType(SizedBox)).evaluate().map((e) => (e.widget as SizedBox).width).whereType<double>().where((w) => w > 100 && w < 800);
    expect(card, contains(360.0), reason: 'the card is 360 wide, not a third of the window');
    await _end(tester);
  });

  test('the demo, on the real clock, still reads an account from the fake daemon', () async {
    await installFakes();
    debugClock = null;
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
