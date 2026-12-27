import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/main.dart' show AppScope;
import 'package:pocket_rig/ui/rig/rig_room.dart';

import 'golden/fixtures.dart';

void main() {
  testWidgets('a long reminder shows two lines of its text, then an ellipsis', (tester) async {
    final store = await installFakes();
    final long = List.filled(60, 'check the staging deploy before lunch').join(' ');
    AppScope.resetClients();
    OpenRigClient.factory = (h) => OpenRigClient(h,
        httpClient: MockClient((req) async => http.Response(
            jsonEncode([
              {'jobId': 'j1', 'policy': 'periodic-reminder', 'targetSession': 'lead@${releaseRig.name}', 'intervalSeconds': 900, 'state': 'active', 'message': long},
            ]),
            200)),
        eventSource: ({rigId, replay, lastEventId}) => const Stream.empty());
    await tester.pumpWidget(MaterialApp(home: phone(store, RemindersScreen(rig: releaseRig, seats: const []))));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    final text = tester.widget<Text>(find.text(long));
    expect(text.maxLines, 2);
    expect(text.overflow, TextOverflow.ellipsis);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 31));
  });
}
