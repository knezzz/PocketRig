import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/chat_cache.dart';
import 'package:pocket_rig/data/chat_sync.dart';
import 'package:pocket_rig/models.dart';

late Directory dir;
late ChatCache db;
final host = Host(id: 'h', name: 'h', address: 'h', sshUser: 'u', privateKeyPem: 'k');

/// The generated command, run by a real /bin/sh, as the host would.
Future<Uint8List> sh(String script) async =>
    Uint8List.fromList((await Process.run('/bin/sh', ['-c', script], stdoutEncoding: null)).stdout as List<int>);

String line(int i, [String pad = '']) => jsonEncode({
      'type': 'user',
      'uuid': 'u$i',
      'timestamp': '2026-11-07T10:00:00.000Z',
      'message': {'content': 'message $i$pad'},
    });

File log(String name, Iterable<String> lines, {bool endNewline = true}) =>
    File('${dir.path}/$name.jsonl')..writeAsStringSync(lines.join('\n') + (endNewline ? '\n' : ''));

Seat seat(String name) => Seat(
    rigId: 'r1', logicalId: name, runtime: 'claude-code', transcriptPath: '${dir.path}/$name.jsonl', sessionName: name);

ChatSync sync(List<String> names, {List<(String, List<String>)>? saw}) => ChatSync(
      host: () => host,
      seats: () => [for (final n in names) seat(n)],
      cache: db,
      exec: sh,
      onLines: (k, l) => saw?.add((k, l)),
    );

void main() {
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('chat-sync-test');
    db = ChatCache(NativeDatabase.memory(), mediaDir: () async => dir);
    openChatKeys.clear();
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  test('a new chat is seeded, then only what is new comes next', () async {
    final f = log('a', [for (var i = 0; i < 5; i++) line(i)]);
    final saw = <(String, List<String>)>[];
    final s = sync(['a'], saw: saw);
    await s.cycle();
    var got = (await db.load('h', 'r1/a'))!;
    expect(got.lines, hasLength(5));
    expect((got.seeded, got.truncated, got.offset), (true, false, f.lengthSync()));
    expect(saw.single.$1, 'r1/a');

    f.writeAsStringSync('${line(5)}\n${line(6)}\n', mode: FileMode.append);
    await s.cycle();
    got = (await db.load('h', 'r1/a'))!;
    expect(got.lines, hasLength(7));
    expect(got.offset, f.lengthSync());

    await s.cycle();
    expect((await db.load('h', 'r1/a'))!.lines, hasLength(7), reason: 'nothing new, nothing duplicated');
  });

  test('a half-written line waits for its newline', () async {
    final f = log('a', [line(0), line(1)], endNewline: false);
    final s = sync(['a']);
    await s.cycle();
    expect((await db.load('h', 'r1/a'))!.lines, hasLength(1));
    f.writeAsStringSync('\n${line(2)}\n', mode: FileMode.append);
    await s.cycle();
    expect((await db.load('h', 'r1/a'))!.lines.map((l) => jsonDecode(l)['uuid']), ['u0', 'u1', 'u2']);
  });

  test('a big log is seeded from its last megabyte, on a whole line, marked truncated', () async {
    final f = log('a', [for (var i = 0; i < 40; i++) line(i, 'x' * 40000)]);
    expect(f.lengthSync(), greaterThan(1 << 20));
    await sync(['a']).cycle();
    final got = (await db.load('h', 'r1/a'))!;
    expect(got.truncated, isTrue);
    expect(got.lines.length, inInclusiveRange(20, 40));
    for (final l in got.lines) {
      expect(() => jsonDecode(l), returnsNormally, reason: 'every stored line is whole');
    }
    expect(jsonDecode(got.lines.last)['uuid'], 'u39');
    expect(got.offset, f.lengthSync());
  });

  test('a log that got shorter, or another log, starts the chat over', () async {
    final f = log('a', [for (var i = 0; i < 6; i++) line(i)]);
    final s = sync(['a']);
    await s.cycle();
    f.writeAsStringSync('${line(100)}\n');
    await s.cycle();
    expect((await db.load('h', 'r1/a'))!.lines.map((l) => jsonDecode(l)['uuid']), ['u100']);
  });

  test('a chat a screen has open is left alone', () async {
    log('a', [line(0)]);
    log('b', [line(0)]);
    openChatKeys.add(openKey('h', 'r1/a'));
    await sync(['a', 'b']).cycle();
    expect(await db.load('h', 'r1/a'), isNull);
    expect(await db.load('h', 'r1/b'), isNotNull);
  });

  test('one line longer than a read still gets through, and a missing log is skipped', () async {
    final f = log('a', [line(0, 'y' * (300 << 10)), line(1)]);
    final s = sync(['a', 'gone']);
    await s.cycle(); // seeds the whole small log: the long line fits the 1 MB seed
    expect((await db.load('h', 'r1/a'))!.lines, hasLength(2));
    f.writeAsStringSync('${line(2, 'z' * (600 << 10))}\n', mode: FileMode.append);
    for (var i = 0; i < 4; i++) {
      await s.cycle(); // 256 KB, 512 KB, 1 MB reads until the line is whole
    }
    expect((await db.load('h', 'r1/a'))!.lines, hasLength(3));
    expect(await db.load('h', 'r1/gone'), isNull);
  });

  test('the parser follows lengths, not lines, and skips noise', () {
    final body = utf8.encode('{"a":"@@pr-log 9 9 9 9 S x"}');
    final out = BytesBuilder()
      ..add(utf8.encode('Welcome banner\n@@pr-log 0 99 5 ${body.length} D /a b.jsonl\n'))
      ..add(body)
      ..add(utf8.encode('\n@@end\n'))
      ..add(utf8.encode('@@pr-log 1 3 0 0 S /c.jsonl\n\n@@end\n'));
    final chunks = parseSyncOutput(out.toBytes());
    expect(chunks.map((c) => (c.index, c.from, c.seed, c.path)), [(0, 5, false, '/a b.jsonl'), (1, 0, true, '/c.jsonl')]);
    expect(utf8.decode(chunks.first.bytes), utf8.decode(body));
    expect(parseSyncOutput(Uint8List.fromList(utf8.encode('@@pr-log 0 9 0 50 D /x\nshort\n'))), isEmpty,
        reason: 'cut-off output is dropped');
  });

  test('a log ending in one line over the seed size still seeds, growing the read', () async {
    log('a', [line(0, 'q' * (1500 << 10))]);
    final s = sync(['a']);
    for (var i = 0; i < 3; i++) {
      await s.cycle(); // 1 MB, then 2 MB
    }
    expect((await db.load('h', 'r1/a'))!.lines, hasLength(1));
  });

  test('a short read is dropped, not mixed into the next chat', () {
    final out = utf8.encode('@@pr-log 0 9 0 10 D /a\nabc\n@@end\n@@pr-log 1 9 0 1 D /b\nx\n@@end\n');
    expect(parseSyncOutput(Uint8List.fromList(out)), isEmpty);
  });

  test('previews come from lines saved before: after a restart and after a screen closes', () async {
    final f = log('a', [line(0)]);
    await db.append('h', 'r1/a', f.path, 0, f.lengthSync(), false, [line(0)]);
    final previews = <String>[];
    final s = ChatSync(host: () => host, seats: () => [seat('a')], cache: db, exec: sh, onLines: (k, l) => previews.add(k));
    await s.cycle();
    expect(previews, ['r1/a']);
    await s.cycle();
    expect(previews, ['r1/a'], reason: 'nothing moved, nothing to preview again');
  });

  test('previews read the last lines without marking the chat opened', () async {
    log('a', [for (var i = 0; i < 5; i++) line(i)]);
    await sync(['a']).cycle(); // a seed: openedAt 0, first to be evicted
    final last = await db.lastLines('h', 'r1/a', 2);
    expect(last.map((l) => jsonDecode(l)['uuid']), ['u3', 'u4']);
    expect((await db.select(db.chats).getSingle()).openedAt, 0);
  });

  test('failures back off from 10 s to 5 minutes', () async {
    final s = ChatSync(host: () => host, seats: () => [seat('a')], cache: db, exec: (_) async => throw StateError('x'));
    log('a', [line(0)]);
    await s.tick();
    expect(s.backoff, const Duration(seconds: 10));
    s.stop();
  });

  test('the default interval is 20 s: three cycles a minute at rest', () {
    final s = ChatSync(host: () => host, seats: () => const [], cache: db);
    expect(s.every, const Duration(seconds: 20));
  });

  test('the timer starts a cycle every [every], not every second one', () async {
    log('a', [line(0)]);
    var runs = 0;
    final s = ChatSync(
        host: () => host,
        seats: () => [seat('a')],
        cache: db,
        every: const Duration(milliseconds: 100),
        exec: (script) async {
          runs++;
          return sh(script);
        });
    await s.cycle(); // warm sqlite and the shell: a cold first cycle outlasts the window and _busy swallows the ticks
    runs = 0;
    s.start(); // one cycle at once, then one per 100 ms
    await Future<void>.delayed(const Duration(milliseconds: 650));
    s.stop();
    expect(runs, greaterThanOrEqualTo(5));
  });

  test('the 1 MB budget goes to the seat asking first, then the latest real reply; the next cycle follows in 1 s', () async {
    final pad = 'x' * 1000;
    for (final n in ['a', 'b', 'c']) {
      log(n, [for (var i = 0; i < 700; i++) line(i, pad)]); // about 750 KB each: two don't fit one cycle
    }
    Seat at(String n, {bool asks = false, DateTime? worked}) => Seat(
        rigId: 'r1', logicalId: n, runtime: 'claude-code', transcriptPath: '${dir.path}/$n.jsonl', sessionName: n,
        needsInput: asks, lastActivityAt: worked);
    final seats = [
      at('a', worked: DateTime(2026, 1, 1)),
      at('b', worked: DateTime(2026, 1, 2)),
      at('c', asks: true),
    ]; // roster order a, b, c
    var runs = 0;
    final s = ChatSync(
        host: () => host,
        seats: () => seats,
        cache: db,
        every: const Duration(hours: 1),
        exec: (script) async {
          runs++;
          return sh(script);
        });
    expect(await s.cycle(), isTrue, reason: 'b was cut short by the budget: more to read');
    expect(await db.cursor('h', 'r1/c'), isNotNull, reason: 'the asking seat first');
    expect((await db.cursor('h', 'r1/b'))!.offset, greaterThan(0), reason: 'then the latest reply');
    expect(await db.cursor('h', 'r1/a'), isNull, reason: 'the oldest waits for the next cycle');

    runs = 0;
    s.start(); // the first cycle at once, then the follow-up about 1 s later: no timer tick (an hour) is waited for
    await Future<void>.delayed(const Duration(milliseconds: 2500));
    s.stop();
    expect(runs, greaterThanOrEqualTo(2));
    expect(await db.cursor('h', 'r1/a'), isNotNull);
  });

  test('a seed over another log keeps what the old session made', () async {
    final old = log('old', [
      jsonEncode({
        'type': 'assistant',
        'uuid': 'w',
        'timestamp': '2026-11-07T10:00:00.000Z',
        'cwd': '/w',
        'message': {
          'id': 'm',
          'content': [
            {'type': 'tool_use', 'id': 't', 'name': 'Write', 'input': {'file_path': '/w/old.txt'}}
          ]
        },
      })
    ]);
    var path = old.path;
    final s = ChatSync(
        host: () => host,
        seats: () => [Seat(rigId: 'r1', logicalId: 'a', runtime: 'claude-code', transcriptPath: path, sessionName: 'a')],
        cache: db,
        exec: sh);
    await s.cycle();
    path = log('new', [line(1)]).path;
    await s.cycle();
    final got = (await db.load('h', 'r1/a'))!;
    expect((got.path, got.seeded, got.lines.length), (path, true, 1));
    expect((await db.watchRigMedia('h', 'r1').first).map((m) => m.ref), ['/w/old.txt']);
  });

  test('chats that do not fit the total budget are not downloaded again and again', () async {
    final small = ChatCache(NativeDatabase.memory(), maxTotalBytes: 1500 * 1000, mediaDir: () async => dir);
    addTearDown(small.close);
    final names = ['a', 'b', 'c', 'd'];
    for (final n in names) {
      log(n, [for (var i = 0; i < 700; i++) line(i, 'x' * 1000)]); // about 750 KB each, unchanged
    }
    var pulled = 0;
    final s = ChatSync(
        host: () => host,
        seats: () => [for (final n in names) seat(n)],
        cache: small,
        exec: (script) async {
          final out = await sh(script);
          pulled += out.length;
          return out;
        });
    for (var i = 0; i < 8; i++) {
      await s.cycle();
    }
    final settled = pulled;
    for (var i = 0; i < 4; i++) {
      expect(await s.cycle(), isFalse, reason: 'nothing behind');
    }
    expect(pulled - settled, lessThan(10 * 1000), reason: 'headers only');
  });

  test('a full cache keeps the asking and the latest chats, and brings back one whose agent starts asking', () async {
    final small = ChatCache(NativeDatabase.memory(), maxTotalBytes: 1700 * 1000, mediaDir: () async => dir);
    addTearDown(small.close);
    for (final n in ['a', 'b', 'c', 'd', 'e']) {
      log(n, [for (var i = 0; i < 700; i++) line(i, 'x' * 1000)]); // about 750 KB each, unchanged: two fit
    }
    var names = ['a', 'b', 'c', 'd'];
    var asking = {'d'};
    final worked = {'a': DateTime(2026, 1, 1), 'b': DateTime(2026, 1, 2), 'c': DateTime(2026, 1, 3), 'd': DateTime(2026, 1, 1)};
    var pulled = 0;
    final s = ChatSync(
        host: () => host,
        seats: () => [
              for (final n in names)
                Seat(rigId: 'r1', logicalId: n, runtime: 'claude-code', transcriptPath: '${dir.path}/$n.jsonl', sessionName: n,
                    needsInput: asking.contains(n), lastActivityAt: worked[n])
            ],
        cache: small,
        exec: (script) async {
          final out = await sh(script);
          pulled += out.length;
          return out;
        });
    Future<List<String>> kept() async => [
          for (final n in names)
            if ((await small.lastLines('h', 'r1/$n', 1)).isNotEmpty) n
        ];
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await s.cycle();
      }
      final before = pulled;
      expect(await s.cycle(), isFalse);
      expect(pulled - before, lessThan(10 * 1000), reason: 'headers only');
    }

    await settle();
    expect(await kept(), containsAll(['c', 'd']));
    expect(await kept(), isNot(contains('a')));

    asking = {'a'}; // evicted, and now it asks
    await settle();
    expect(await kept(), contains('a'));

    names = [...names, 'e']; // an agent that first appears later, asking
    asking = {'a', 'e'};
    await settle();
    expect(await kept(), containsAll(['a', 'e']));
  });

  for (final how in ['two ask at once', 'the first pull fails']) {
    test('an evicted chat still comes back when $how', () async {
      final small = ChatCache(NativeDatabase.memory(), maxTotalBytes: 2600 * 1000, mediaDir: () async => dir);
      addTearDown(small.close);
      final names = ['a', 'b', 'c', 'd', 'e'];
      for (final n in names) {
        log(n, [for (var i = 0; i < 1100; i++) line(i, 'x' * 1000)]); // over 1 MB each: one fills a cycle
      }
      var asking = <String>{};
      var fail = false;
      final s = ChatSync(
          host: () => host,
          seats: () => [
                for (final (i, n) in names.indexed)
                  Seat(rigId: 'r1', logicalId: n, runtime: 'claude-code', transcriptPath: '${dir.path}/$n.jsonl',
                      sessionName: n, needsInput: asking.contains(n), lastActivityAt: DateTime(2026, 1, 1 + i))
              ],
          cache: small,
          exec: (script) async => fail ? throw StateError('network') : await sh(script));
      Future<List<String>> kept() async => [
            for (final n in names)
              if ((await small.lastLines('h', 'r1/$n', 1)).isNotEmpty) n
          ];
      for (var i = 0; i < 12; i++) {
        await s.cycle();
      }
      expect(await kept(), isNot(contains('a')), reason: 'the oldest was evicted');

      asking = how.startsWith('two') ? {'a', 'b'} : {'a'};
      if (!how.startsWith('two')) {
        fail = true;
        await expectLater(s.cycle(), throwsStateError);
        fail = false;
      }
      for (var i = 0; i < 12; i++) {
        await s.cycle();
      }
      expect(await kept(), containsAll(asking));
    });
  }
}
