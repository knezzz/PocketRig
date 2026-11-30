import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/widgets.dart' show SizedBox;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/data/chat_cache.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/data/needs_you.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';

import 'golden/fixtures.dart';

String _log(List<Map<String, Object?>> content) => jsonEncode({
      'type': 'assistant',
      'uuid': 'a1',
      'timestamp': '2026-11-30T09:00:00Z',
      'cwd': '/w',
      'message': {'id': 'm1', 'content': content},
    });

class _Cache extends ChatCache {
  _Cache(this.lines) : super(NativeDatabase.memory());
  final List<String> lines;
  @override
  Future<List<String>> lastLines(String hostId, String key, int n) async => lines;
}

void main() {
  const bash = {'type': 'tool_use', 'id': 't1', 'name': 'Bash', 'input': {'command': 'npm run test:integration', 'description': 'Run the suite'}};

  test('from a log: the call with no result is the ask; a finished call or a question is not', () {
    final a = PermissionAsk.fromLog([_log([bash])])!;
    expect((a.tool, a.detail, a.isPermission), ('Bash', 'npm run test:integration', true));
    expect(a.question('lead'), 'Allow lead to run this command?');
    expect(PermissionAsk.fromLog([_log([bash]), jsonEncode({'type': 'user', 'uuid': 'u1', 'message': {'content': [{'type': 'tool_result', 'tool_use_id': 't1', 'content': 'ok'}]}})]), isNull);
    expect(PermissionAsk.fromLog([_log([{'type': 'tool_use', 'id': 't2', 'name': 'AskUserQuestion', 'input': {'questions': []}}])]), isNull);
    expect(PermissionAsk.fromLog(const []), isNull);
  });

  test('from a terminal prompt: Claude\'s Bash dialog and another agent\'s command prompt', () {
    final claude = PermissionAsk.fromScreen('''
 Some earlier output

╭──────────────────────────────────────────────╮
│ Bash command                                 │
│                                              │
│   npm run test:integration                   │
│   Run the suite                              │
│                                              │
│ Do you want to proceed?                      │
│ ❯ 1. Yes                                     │
│   2. Yes, and don't ask again for npm run    │
│   3. No, and tell Claude what to do instead  │
╰──────────────────────────────────────────────╯
''')!;
    expect((claude.tool, claude.detail), ('Bash', 'npm run test:integration'));
    final codex = PermissionAsk.fromScreen('''
  Would you like to run the following command?

  \$ git push origin main

› 1. Yes, proceed (y)
  2. No, and tell Codex what to do differently (esc)
''')!;
    expect((codex.tool, codex.detail, codex.isPermission), (null, 'git push origin main', true));
    expect(PermissionAsk.fromScreen('just a shell prompt\n\$ '), isNull);
    expect(PermissionAsk.fromScreen(''), isNull);
  });

  test('a permission_prompt seat with no log and no screen says to open its terminal, shortly', () {
    final s = Seat(rigId: 'r', logicalId: 'lead', needsInput: true, needsInputReason: 'permission_prompt');
    final a = PermissionAsk.from(s);
    expect(a.isPermission, isTrue);
    expect(a.detail, 'Needs approval, open its terminal');
    s.askTool = 'Bash';
    s.askDetail = 'ls';
    expect(PermissionAsk.from(s).question('lead'), 'Allow lead to run this command?');
  });

  Future<Seat> leadAfterRefresh(WidgetTester tester, List<String> log, {String Function(String cmd)? screen}) async {
    final store = await installFakes();
    final shell = SshExec.debugConnect!;
    SshExec.debugConnect = (h) async => SshExec.fake((cmd) async => cmd.contains('capture-pane') && screen != null ? screen(cmd) : (await shell(h)).run(cmd));
    chatCache = _Cache(log);
    addTearDown(() => chatCache = null);
    OpenRigClient.factory = (h) {
      final inner = fakeDaemon(h);
      return OpenRigClient(h,
          eventSource: ({rigId, replay, lastEventId}) => const Stream.empty(),
          httpClient: MockClient((req) async {
            final res = await inner.get(req.url);
            if (!req.url.path.endsWith('/nodes')) return res;
            Object? edit(Object? j) => switch (j) {
                  List() => [for (final e in j) edit(e)],
                  Map() when j['logicalId'] == 'lead' => {
                      ...j,
                      'activityState': {
                        ...(j['activityState'] as Map),
                        'needsInput': {'count': 1, 'reason': 'permission_prompt'}
                      }
                    },
                  Map() => {for (final e in j.entries) e.key: edit(e.value)},
                  _ => j,
                };
            return http.Response(jsonEncode(edit(jsonDecode(res.body))), 200);
          }));
    };
    store.active!.privateKeyPem = 'test-key'; // the feed reads a screen only on a host it can reach
    final feed = fleet.feedFor(store.active!);
    await tester.runAsync(() => feed.refresh());
    return feed.rigs.firstWhere((r) => r.rig.id == 'r-conveyor').seats.firstWhere((s) => s.logicalId == 'lead');
  }

  testWidgets('the feed reads a permission_prompt seat\'s pending Bash call from its log, so every row says the command', (tester) async {
    final lead = await leadAfterRefresh(tester, [_log([bash])]);
    expect(lead.needsInputReason, 'permission_prompt');
    final ask = PermissionAsk.from(lead);
    expect(ask.question('lead'), 'Allow lead to run this command?');
    expect(ask.detail, 'npm run test:integration');
    expect(ask.alwaysScope, 'npm run', reason: 'Always allow is scoped the way the terminal does');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('with no pending call in the log, the feed reads the terminal\'s prompt', (tester) async {
    final lead = await leadAfterRefresh(tester, const [],
        screen: (_) => '@@screen\tlead@conveyor\nBash command\n\n  make release\n\nDo you want to proceed?\n❯ 1. Yes\n  2. No\n');
    final ask = PermissionAsk.from(lead);
    expect((ask.tool, ask.detail), ('Bash', 'make release'));
    await tester.pumpWidget(const SizedBox());
  });
}
