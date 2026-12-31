import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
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

  /// Holds every answer until completed: a slow computer.
  Completer<void>? gate;

  /// Paths answered with a server error.
  final broken = <String>{};

  /// Paths whose connection drops.
  final dropped = <String>{};

  Future<http.Response> handle(http.Request req) async {
    if (down) throw http.ClientException('no route');
    if (always != null) return always!;
    final path = req.url.queryParameters['path']!;
    await gate?.future;
    if (dropped.contains(path)) {
      (req.url.path == '/api/files/read' ? reads : lists).add(path);
      throw http.ClientException('connection dropped');
    }
    if (broken.contains(path)) return http.Response(jsonEncode({'error': 'read_failed'}), 500);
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

class _Asker extends StatefulWidget {
  const _Asker(this.press, this.hosts, {super.key});
  final Press press;
  final List<Host> hosts;
  @override
  State<_Asker> createState() => _AskerState();
}

class _AskerState extends State<_Asker> {
  @override
  void initState() {
    super.initState();
    widget.press.refresh(widget.hosts);
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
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

  test('a slow computer holds nobody back, and asking again shares its read', () async {
    final (slow, ds) = computer();
    final (fast, df) = computer();
    ds.add('2030-01-02', 'one.md', post('2030-01-02', 'Slow'));
    df.add('2030-01-02', 'two.md', post('2030-01-02', 'Fast'));
    ds.gate = Completer();
    final press = Press();
    final first = press.refresh([slow, fast]);
    final again = press.refresh([slow, fast]);
    await pumpEventQueue();
    expect([for (final p in press.posts) p.title], ['Fast']);
    expect(press.states, {fast.id: PressState.posts});
    ds.gate!.complete();
    await Future.wait([first, again]);
    expect(press.posts, hasLength(2));
    expect(ds.lists, ['project/press', 'project/press/2030-01-02/posts']);

    // A view that asks for the fast one alone does not wait for the slow one.
    ds.gate = Completer();
    final both = press.refresh([slow, fast]);
    await press.refresh([fast]).timeout(const Duration(seconds: 1));
    ds.gate!.complete();
    await both;
  });

  test('a day that cannot be listed leaves the other days', () async {
    final (a, d) = computer();
    d.add('2030-01-03', 'new.md', post('2030-01-03', 'New'));
    d.add('2030-01-02', 'old.md', post('2030-01-02', 'Old'));
    d.broken.add('project/press/2030-01-02/posts');
    final press = Press();
    await press.refresh([a]);
    expect([for (final p in press.posts) p.title], ['New']);
    expect(press.states[a.id], PressState.failed);
  });

  test('a correction that cannot be read never shows the older words as current', () async {
    final (a, d) = computer();
    d.add('2030-01-02', 'one.r2.md', post('2030-01-02', 'Corrected'));
    final press = Press();
    await press.refresh([a]);
    d.add('2030-01-02', 'one.md', post('2030-01-02', 'Wrong words'));
    d.add('2030-01-02', 'one.r10.md', post('2030-01-02', 'Corrected again'));
    d.broken.add('project/press/2030-01-02/posts/one.r10.md');
    await press.refresh([a]);
    expect([for (final p in press.posts) p.title], ['Corrected']);
    expect(press.states[a.id], PressState.failed);
    d.broken.clear();
    await press.refresh([a]);
    expect([for (final p in press.posts) p.title], ['Corrected again']);
  });

  test('only the newest are read and kept, across computers and within a long day', () async {
    final (a, da) = computer();
    final (b, db) = computer();
    for (var i = 0; i < 200; i++) {
      da.add('2030-01-02', 'a$i.md', post('2030-01-02', 'A$i'));
    }
    for (var i = 0; i < 5; i++) {
      db.add('2030-01-03', 'b$i.md', post('2030-01-03', 'B$i', extra: 'at: 2030-01-03T08:00:00Z\n'));
    }
    final press = Press();
    await press.refresh([a, b]);
    expect(press.posts, hasLength(Press.latest));
    expect(press.posts.where((p) => p.host.id == b.id), hasLength(5));
    expect(da.reads, hasLength(Press.latest));
  });

  test('a long run of day folders without posts is not all listed', () async {
    final (a, d) = computer();
    for (var i = 1; i <= 90; i++) {
      final day = DateTime.utc(2030, 1, i).toIso8601String().substring(0, 10);
      d.files['project/press/$day/journals/j.html'] = 'x';
    }
    await Press().refresh([a]);
    expect(d.lists, hasLength(1 + Press.days));
  });

  test('an edited computer is on its posts', () async {
    final (a, d) = computer();
    d.add('2030-01-02', 'one.md', post('2030-01-02', 'One'));
    final press = Press();
    await press.refresh([a]);
    final edited = Host(id: a.id, name: 'renamed', address: 'new.${a.address}', sshUser: 'u');
    await press.refresh([edited]);
    expect(press.posts.single.host, same(edited));
  });

  test('a long run of spaces in a header is read at once', () {
    final (a, _) = computer();
    final watch = Stopwatch()..start();
    parsePost(post('2030-01-02', 'T', extra: 'summary: x${' ' * 40000}y\n'), host: a, date: '2030-01-02', slug: 's', modified: DateTime(2030));
    expect(watch.elapsedMilliseconds, lessThan(500));
  });

  test('times and dates Studio refuses are refused', () {
    final (a, _) = computer();
    PressPost? read(String at) => parsePost(post('2030-01-02', 'T', extra: 'at: $at\n'), host: a, date: '2030-01-02', slug: 's');
    expect(read('2030-01-02T08:00:00Z'), isNotNull);
    expect(read('2030-01-02T08:00:00'), isNull);
    expect(read('2030-13-45T08:00:00Z'), isNull);
    expect(read('2030-01-02T99:99:00Z'), isNull);
    expect(read('2030-01-02T08:00:00+99:00'), isNull);
    expect(pressLink('https:foo'), isNull);
    expect(pressLink('/home/2030-99-99/posts/one'), isNull);
  });

  test('a bad link is text, not an error', () {
    for (final text in ['/work/item/%FF', '/agents/%E0%A4%A', '/work/item/..%2F..%2Fx', '/home/2030-01-02/posts/..%2Fx']) {
      expect(pressLink(text), isNull, reason: text);
    }
  });

  testWidgets('a view may ask from initState while another listens, also with a removed or edited computer', (tester) async {
    final (a, da) = computer();
    final (b, db) = computer();
    da.add('2030-01-02', 'one.md', post('2030-01-02', 'One'));
    db.add('2030-01-02', 'two.md', post('2030-01-02', 'Two'));
    final press = Press();
    // The asker is built on its own, apart from the listener, as when a second screen opens over the first.
    final asker = ValueNotifier<Widget>(const SizedBox());
    Future<void> ask(int n, List<Host> hosts) async {
      asker.value = _Asker(press, hosts, key: ValueKey(n));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'ask $n');
    }

    await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Column(children: [
          ListenableBuilder(listenable: press, builder: (context, _) => Text('${press.posts.length} posts')),
          ValueListenableBuilder<Widget>(valueListenable: asker, builder: (context, widget, _) => widget),
        ])));
    await ask(1, [a, b]);
    expect(find.text('2 posts'), findsOneWidget);
    // The same computers, then one edited and one gone.
    await ask(2, [a, b]);
    await ask(3, [Host(id: a.id, name: 'renamed', address: a.address, sshUser: 'u')]);
    expect(find.text('1 posts'), findsOneWidget);
  });

  test('a dropped connection keeps what was read and is not asked again', () async {
    final (a, d) = computer();
    d.add('2030-01-03', 'kept.md', post('2030-01-03', 'Kept'));
    d.add('2030-01-03', 'lost.md', post('2030-01-03', 'Lost'));
    d.add('2030-01-02', 'older.md', post('2030-01-02', 'Older'));
    d.dropped.add('project/press/2030-01-03/posts/lost.md');
    final press = Press();
    await press.refresh([a]);
    expect([for (final p in press.posts) p.title], ['Kept']);
    expect(press.states[a.id], PressState.failed);
    expect(d.lists, isNot(contains('project/press/2030-01-02/posts')));
  });

  test('a day that was shown and can no longer be listed stays', () async {
    final (a, d) = computer();
    d.add('2030-01-03', 'new.md', post('2030-01-03', 'New'));
    d.add('2030-01-02', 'old.md', post('2030-01-02', 'Old'));
    final press = Press();
    await press.refresh([a]);
    final states = press.states;
    for (final broken in [d.broken, d.dropped]) {
      broken.add('project/press/2030-01-02/posts');
      await press.refresh([a]);
      expect([for (final p in press.posts) p.title], unorderedEquals(['New', 'Old']));
      expect(press.states[a.id], PressState.failed);
      broken.clear();
    }
    expect(press.states, isNot(same(states)));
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
