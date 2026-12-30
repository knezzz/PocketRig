import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' show MockClient;
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/data/press.dart';
import 'package:pocket_rig/models.dart';

String post(String date, String title, {String extra = '', String body = 'Body text.'}) =>
    '---\nkind: post\ndate: $date\nauthor: writer@demo\ntitle: "$title"\n$extra---\n$body';

/// One computer's workspace: files by path under project/press.
class Daemon {
  final files = <String, String>{};
  final mtimes = <String, String>{};
  final reads = <String>[], lists = <String>[];
  var down = false;
  http.Response? always;

  Future<http.Response> handle(http.Request req) async {
    if (down) throw http.ClientException('no route');
    if (always != null) return always!;
    final path = req.url.queryParameters['path']!;
    http.Response ok(Object body) => http.Response(jsonEncode(body), 200);
    if (req.url.path == '/api/files/read') {
      reads.add(path);
      return ok({'content': files[path], 'truncated': false});
    }
    lists.add(path);
    final under = [for (final f in files.keys) if (f.startsWith('$path/')) f.substring(path.length + 1)];
    if (under.isEmpty) return http.Response(jsonEncode({'error': 'stat_failed', 'message': 'ENOENT: no such file'}), 404);
    return ok({
      'entries': [
        for (final n in {for (final u in under) u.split('/').first})
          under.contains(n)
              ? {'name': n, 'type': 'file', 'size': files['$path/$n']!.length, 'mtime': mtimes['$path/$n'] ?? '2030-01-01T00:00:00Z'}
              : {'name': n, 'type': 'dir'},
      ],
    });
  }

  void add(String date, String name, String text) => files['project/press/$date/posts/$name'] = text;
}

void main() {
  var next = 0;
  final daemons = <String, Daemon>{};
  late OpenRigClient Function(Host) factory;
  setUp(() {
    factory = OpenRigClient.factory;
    OpenRigClient.factory = (h) => OpenRigClient(h, httpClient: MockClient(daemons[h.id]!.handle));
  });
  tearDown(() => OpenRigClient.factory = factory);

  (Host, Daemon) computer() {
    final id = 'press${next++}';
    return (Host(id: id, name: id, address: '$id.test', sshUser: 'u'), daemons[id] = Daemon());
  }

  test('posts from every computer, newest first, with the highest readable revision and bad files skipped', () async {
    final (a, da) = computer();
    final (b, db) = computer();
    da.add('2030-01-02', 'one.md', post('2030-01-02', 'First', extra: 'at: 2030-01-02T08:00:00Z\nsummary: \'It\'\'s short\'\nneeds:\n  - ND-1\n'));
    da.add('2030-01-02', 'fixed.md', post('2030-01-02', 'Old words', extra: 'at: 2030-01-02T07:00:00Z\n'));
    da.add('2030-01-02', 'fixed.r2.md', post('2030-01-02', 'Corrected', extra: 'at: 2030-01-02T07:00:00Z\n'));
    da.add('2030-01-02', 'fixed.r3.md', 'no header');
    da.add('2030-01-02', 'bad.md', 'no header');
    da.add('2030-01-02', '.draft.md', post('2030-01-02', 'Draft'));
    db.add('2030-01-02', 'two.md', post('2030-01-02', 'Second', extra: 'at: 2030-01-02T09:00:00+00:00\n'));
    final press = Press();
    await press.refresh([a, b]);
    expect([for (final p in press.posts) (p.title, p.host.id)], [('Second', b.id), ('First', a.id), ('Corrected', a.id)]);
    final first = press.posts[1];
    expect((first.summary, first.author, first.body, first.date, first.slug), ("It's short", 'writer@demo', 'Body text.', '2030-01-02', 'one'));
    expect(press.states, {a.id: PressState.posts, b.id: PressState.posts});
  });

  test('old days are not read, unchanged files are not read again, and a changed one is', () async {
    final (a, d) = computer();
    for (var i = 0; i < Press.latest; i++) {
      d.add('2030-01-05', 'p$i.md', post('2030-01-05', 'New $i'));
    }
    d.add('2030-01-04', 'old.md', post('2030-01-04', 'Old'));
    final press = Press();
    await press.refresh([a]);
    expect(press.posts, hasLength(Press.latest));
    expect(d.lists, isNot(contains('project/press/2030-01-04/posts')));
    d.reads.clear();
    await press.refresh([a]);
    expect(d.reads, isEmpty);
    d.mtimes['project/press/2030-01-05/posts/p3.md'] = '2030-01-05T10:00:00Z';
    await press.refresh([a]);
    expect(d.reads, ['project/press/2030-01-05/posts/p3.md']);
  });

  test('no posts, an older daemon and no connection are told apart, and a lost computer keeps what it gave', () async {
    final (empty, _) = computer();
    final (old, o) = computer();
    final (gone, g) = computer();
    o.always = http.Response('404 Not Found', 404);
    g.add('2030-01-02', 'one.md', post('2030-01-02', 'Kept'));
    final press = Press();
    await press.refresh([empty, old, gone]);
    expect(press.states, {empty.id: PressState.none, old.id: PressState.unsupported, gone.id: PressState.posts});
    g.down = true;
    await press.refresh([empty, old, gone]);
    expect(press.states[gone.id], PressState.failed);
    expect(press.posts.single.title, 'Kept');
    await press.refresh([empty]);
    expect(press.posts, isEmpty);
  });

  test('links go to a thing in the app, the web, or stay text', () {
    expect(pressLink('/work/item/qitem-1'), isA<PressWorkItem>().having((l) => l.id, 'id', 'qitem-1'));
    expect(pressLink('/agents/lead@demo?tab=work'), isA<PressAgent>());
    expect(pressLink('/home/2030-01-02/posts/one'), isA<PressPostLink>().having((l) => l.slug, 'slug', 'one'));
    expect(pressLink('https://example.com/x'), isA<PressWeb>());
    for (final text in ['/files/workspace/a.md', '/home/2030-01-02/front-page', 'file:///etc/x', 'notes.md', '//host/work/item/1', null]) {
      expect(pressLink(text), isNull, reason: '$text');
    }
  });
}
