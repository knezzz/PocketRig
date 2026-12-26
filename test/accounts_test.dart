import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/clock.dart' show debugClock;
import 'package:pocket_rig/data/accounts.dart';
import 'package:pocket_rig/data/usage_rings.dart';
import 'package:pocket_rig/models.dart';

import 'golden/fixtures.dart' show installFakes;

final a = Host(id: 'a', name: 'studio', address: 'studio.local', sshUser: 'me');
final b = Host(id: 'b', name: 'build', address: 'build.local', sshUser: 'me');

const email = 'someone@example.test';

Map<String, Object?> window(int mins, num used, {String resets = '2026-12-08T20:00:00Z', String seen = '2026-12-08T18:00:00Z'}) =>
    {'window': 'native', 'durationMins': mins, 'usedPercent': used, 'resetsAt': resets, 'observedAt': seen};

Map<String, Object?> row(String provider, Map<String, Object?> identity, List<Map<String, Object?>> windows, {bool latest = true}) => {
      'provider': provider,
      'identity': identity,
      'source': {'kind': provider == 'codex' ? 'codex_app_server' : 'claude_statusline_samples', 'host': 'local'},
      'latestFromSource': latest,
      'windows': windows,
    };

Map<String, Object?> claude({String? org = 'org-1', String? mail = email, num used = 40, String resets = '2026-12-08T20:00:00Z', String seen = '2026-12-08T18:00:00Z'}) =>
    row('claude', {'orgId': org, 'email': mail, 'limitId': 'all models'}, [window(300, used, resets: resets, seen: seen)]);

Map<String, Object?> codex({String? account = 'acc-1', String? workspace, String limit = 'codex', num used = 10}) => row(
    'codex', {'accountId': account, 'workspaceId': workspace, 'limitId': limit, 'email': email}, [window(10080, used + 1), window(300, used)]);

const hostUsage = [
  {
    'host': 'local',
    'provider': 'claude',
    'windows': [
      {'window': 'five_hour', 'usedPercent': 12, 'resetsAt': '2026-12-08T20:00:00Z', 'asOf': '2026-12-08T18:00:00Z'}
    ]
  }
];

Map<String, List<AccountReading>> shared(Map<String, Object?> onA, Map<String, Object?> onB) => shareAccounts({
      'a': accountReadings(a, {'usage': [onA]}),
      'b': accountReadings(b, {'usage': [onB]}),
    });

List<int> used(Map<String, List<AccountReading>> m) => [m['a']!.single.windows.first.usedPercent, m['b']!.single.windows.first.usedPercent];

void main() {
  // The fixtures' windows reset at 20:00 on 2026-12-08: before that, they have a reading.
  setUp(() => debugClock = DateTime.utc(2026, 12, 8, 19));
  tearDown(() => debugClock = null);

  test('one Claude account on two computers: each keeps its entry, both show the freshest numbers', () {
    final m = shared(claude(used: 40, seen: '2026-12-08T17:00:00Z'), claude(used: 55, resets: '2026-12-08T20:01:30Z'));
    expect(used(m), [55, 55]);
    expect([m['a']!.single.email, m['b']!.single.email], [email, email]);
  });

  test('kept apart: another organisation, no id, no email, or reset times more than 2 minutes apart', () {
    for (final other in [claude(used: 55, org: 'org-2'), claude(used: 55, org: null), claude(used: 55, mail: null), claude(used: 55, resets: '2026-12-08T20:02:30Z')]) {
      expect(used(shared(claude(used: 40), other)), [40, 55]);
    }
  });

  test('Codex: 5h and weekly by their length; the account id, else the workspace, with the limit bucket', () {
    final mine = accountReadings(a, {'usage': [codex(limit: 'other', used: 70), codex()]}).single;
    expect([for (final w in mine.windows) '${w.window} ${w.usedPercent}'], ['five_hour 10', 'weekly 11'], reason: 'the codex bucket');
    expect(used(shared(codex(), codex(used: 30))).toSet().length, 1);
    expect(used(shared(codex(account: null, workspace: 'w'), codex(account: null, workspace: 'w', used: 30))).toSet().length, 1);
    expect(used(shared(codex(), codex(limit: 'other', used: 30))), [10, 30]);
    expect(used(shared(codex(account: null), codex(account: null, used: 30))), [10, 30]);
  });

  test('an older daemon or the setting off: today\'s numbers, no account; an earlier login\'s row is not shown', () {
    for (final status in <Map<String, Object?>>[
      {'hostUsage': hostUsage},
      {'hostUsage': hostUsage, 'usage': [row('claude', {'email': email, 'orgId': 'o'}, [window(300, 99)], latest: false)]},
    ]) {
      final r = accountReadings(a, status).single;
      expect([r.email, r.key, r.windows.single.usedPercent], [null, null, 12]);
    }
  });

  test('the account is read again without holding anything up, and the email reaches neither widget storage nor errors', () async {
    addTearDown(() {
      accountsNow.reset();
      OpenRigClient.factory = OpenRigClient.new;
    });
    final posted = <String>[];
    OpenRigClient.factory = (h) => OpenRigClient(h, httpClient: MockClient((req) async {
          if (req.method == 'POST') {
            posted.add((jsonDecode(req.body) as Map)['provider'] as String);
            return http.Response('{}', 200);
          }
          return http.Response(jsonEncode({'hostUsage': hostUsage, 'usage': [claude(used: posted.isEmpty ? 40 : 60)]}), 200);
        }));
    await accountsNow.fetch([a]);
    expect(posted..sort(), ['claude', 'codex']);
    expect(accountsNow.value['a']!.single.windows.single.usedPercent, 60);
    expect(jsonEncode(usageRingsJson(await fetchUsage([a]))), isNot(contains(email)));
  });

  test('the strip, rings and widgets json read the current login (usage[]), not the hostUsage seat reading', () async {
    addTearDown(() {
      OpenRigClient.factory = OpenRigClient.new;
    });
    OpenRigClient.factory = (h) => OpenRigClient(h, httpClient: MockClient((req) async => http.Response(jsonEncode({'hostUsage': hostUsage, 'usage': [claude(used: 77)]}), 200)));
    final got = (await fetchUsage([a])).single.$2;
    expect(got.single.provider, 'claude');
    expect(got.single.windows.single.usedPercent, 77, reason: 'the account line\'s 77, not the seat\'s 12');
  });

  test('no usage[]: the daemon is not asked to read anything', () async {
    addTearDown(() {
      accountsNow.reset();
      OpenRigClient.factory = OpenRigClient.new;
    });
    var posts = 0;
    OpenRigClient.factory = (h) => OpenRigClient(h, httpClient: MockClient((req) async {
          if (req.method == 'POST') posts++;
          return http.Response(jsonEncode({'hostUsage': hostUsage}), 200);
        }));
    await accountsNow.fetch([a]);
    expect(posts, 0);
    expect(accountsNow.value['a']!.single.email, isNull);
  });

  testWidgets('accounts are read only while a screen watches: once as it opens, then every 5 minutes', (tester) async {
    addTearDown(() {
      accountsNow.reset();
      OpenRigClient.factory = OpenRigClient.new;
    });
    var posts = 0, gets = 0;
    OpenRigClient.factory = (h) => OpenRigClient(h, httpClient: MockClient((req) async {
          req.method == 'POST' ? posts++ : gets++;
          return http.Response(jsonEncode({'usage': [claude()]}), 200);
        }));
    // The app's own usage refresh, with no screen showing accounts: nothing about accounts.
    final store = await installFakes();
    OpenRigClient.factory = (h) => OpenRigClient(h, httpClient: MockClient((req) async {
          req.method == 'POST' ? posts++ : gets++;
          return http.Response(jsonEncode({'hostUsage': hostUsage, 'usage': [claude()]}), 200);
        }));
    await tester.runAsync(() => UsageRingsRefresher(store).refresh());
    await tester.pump(const Duration(minutes: 11));
    expect(posts, 0, reason: 'no listener, no refresh');

    gets = 0;
    final stop = accountsNow.watch(() => [a]);
    await tester.pump();
    await tester.pump();
    expect(posts, 2, reason: 'once as it opens');
    await tester.pump(const Duration(minutes: 4));
    expect(posts, 2);
    await tester.pump(const Duration(minutes: 1));
    await tester.pump();
    expect(posts, 4);
    stop();
    gets = 0;
    await tester.pump(const Duration(minutes: 20));
    expect([posts, gets], [4, 0], reason: 'gone: nothing more');
  });

  test('a computer that stops answering keeps its account name, and shows numbers only from another on that account', () async {
    addTearDown(() {
      accountsNow.reset();
      OpenRigClient.factory = OpenRigClient.new;
    });
    final down = <String>{};
    OpenRigClient.factory = (h) => OpenRigClient(h, httpClient: MockClient((req) async {
          if (down.contains(h.id)) throw http.ClientException('gone');
          return http.Response(jsonEncode({'usage': [claude(used: h.id == 'a' ? 40 : 55)]}), 200);
        }));
    await accountsNow.fetch([a, b]);
    down.add('a');
    await accountsNow.fetch([a, b]);
    var r = accountsNow.value['a']!.single;
    expect([r.email, r.offline, r.windows.single.usedPercent], [email, true, 55], reason: 'borrowed from the online one');
    down.add('b');
    await accountsNow.fetch([a, b]);
    r = accountsNow.value['a']!.single;
    expect([r.email, r.windows], [email, isEmpty], reason: 'nobody online: the name alone');
  });
}
