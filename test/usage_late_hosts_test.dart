import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart';
import 'package:pocket_rig/data/usage_rings.dart';
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/recent_screen.dart';
import 'package:pocket_rig/ui/theme.dart';

import 'golden/fixtures.dart';

void main() {
  testWidgets('Needs you asks the usage again when its computers arrive late, not only once with the hosts of its first frame', (tester) async {
    await installFakes();
    FlutterSecureStorage.setMockInitialValues({}); // no saved computers yet
    usageNow.reset();
    final store = HostStore();
    await tester.runAsync(store.load);
    await tester.pumpWidget(AppScope(store: store, child: MaterialApp(theme: buildTheme(Tokens.light, Brightness.light), home: const RecentScreen())));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(usageNow.value, isEmpty, reason: 'no computers yet: nothing to read');

    await tester.runAsync(() => store.upsert(macbook)); // the computers are read late
    await tester.pump();
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
    expect([for (final (h, _) in usageNow.value) h.id], [macbook.id]);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
  });

  test('a read running for other computers is waited out, then the new computers get their own read', () async {
    usageNow.reset();
    final a = Host(id: 'a', name: 'a', address: '127.0.0.1', sshUser: 'me');
    final b = Host(id: 'b', name: 'b', address: '127.0.0.1', sshUser: 'me');
    final first = usageNow.fetch([a]);
    final second = usageNow.fetch([a, b]);
    await Future.wait([first, second]);
    expect([for (final (h, _) in usageNow.value) h.id], ['a', 'b']);
  });
}
