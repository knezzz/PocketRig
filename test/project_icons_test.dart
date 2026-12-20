import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/project_icons.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/ui/project_tile.dart';
import 'package:pocket_rig/ui/theme.dart';

import 'golden/fixtures.dart';

/// The app's own 32 px icon (a real, square picture).
final onePx = File('macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_32.png').readAsBytesSync();

/// A PNG header saying [w] x [h] (enough for the search to read the size; not a picture), padded to [pad] bytes.
Uint8List png(int w, int h, {int pad = 100}) {
  final b = BytesBuilder()
    ..add([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82])
    ..add([w >> 24, w >> 16 & 255, w >> 8 & 255, w & 255, h >> 24, h >> 16 & 255, h >> 8 & 255, h & 255]);
  b.add(List.filled(pad, 7));
  return b.toBytes();
}

void main() {
  late Directory root;
  setUp(() => root = Directory(Directory.systemTemp.createTempSync('icons').resolveSymbolicLinksSync()));
  tearDown(() => root.deleteSync(recursive: true));

  void put(String rel, List<int> bytes) {
    final f = File('${root.path}/$rel')..createSync(recursive: true);
    f.writeAsBytesSync(bytes);
  }

  /// What the host's command finds for [folders], run here with a real shell.
  Map<String, Uint8List?> search(List<String> folders, {int budget = iconRunBudget}) {
    final r = Process.runSync('/bin/sh', ['-c', projectIconScript([for (final f in folders) '${root.path}/$f'], budget: budget)]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    return {for (final e in parseProjectIcons(r.stdout as String).entries) e.key.substring(root.path.length + 1): e.value};
  }

  test('the places are tried in order: iOS before Android before web', () {
    put('a/android/app/src/main/res/mipmap-xxhdpi/ic_launcher.png', png(192, 192));
    put('a/ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-60.png', png(60, 60));
    put('a/web/icons/Icon-512.png', png(512, 512));
    put('b/android/app/src/main/res/mipmap-xxhdpi/ic_launcher.png', png(192, 192));
    put('b/web/icons/Icon-512.png', png(512, 512));
    put('c/web/icons/Icon-512.png', png(512, 512));
    put('c/icon.png', png(300, 300));
    final got = search(['a', 'b', 'c']);
    expect(got['a'], png(60, 60), reason: 'iOS wins over the bigger web icon');
    expect(got['b'], png(192, 192));
    expect(got['c'], png(512, 512), reason: 'web before the root icon');
  });

  test('the smallest square at least 256 px, else the largest below; a 1024 is not pulled when a 512 is there', () {
    const d = 'a/ios/Runner/Assets.xcassets/AppIcon.appiconset';
    put('$d/i20.png', png(20, 20));
    put('$d/i512.png', png(512, 512));
    put('$d/i1024.png', png(1024, 1024));
    put('$d/i256.png', png(256, 256));
    put('b/macos/Runner/Assets.xcassets/AppIcon.appiconset/i16.png', png(16, 16));
    put('b/macos/Runner/Assets.xcassets/AppIcon.appiconset/i128.png', png(128, 128));
    put('b/macos/Runner/Assets.xcassets/AppIcon.appiconset/wide.png', png(300, 200));
    final got = search(['a', 'b']);
    expect(got['a'], png(256, 256));
    expect(got['b'], png(128, 128), reason: 'under 256 the largest square; the wide one is not square');
  });

  test('no icon: none; a folder that is not there: nothing; a file over 1 MB is not read', () {
    put('a/README.md', [65]);
    put('b/icon.png', png(512, 512, pad: iconFileCap));
    final got = search(['a', 'b', 'gone']);
    expect(got.containsKey('a') && got['a'] == null, isTrue);
    expect(got['b'], isNull);
    expect(got.containsKey('gone'), isFalse);
  });

  test('it stays inside the folder: a symlinked folder or file is skipped, even when it points at a real icon', () {
    final out = Directory('${root.path}/outside')..createSync();
    File('${out.path}/Icon.png').writeAsBytesSync(png(512, 512));
    Directory('${root.path}/a').createSync();
    Link('${root.path}/a/web').createSync(out.path);
    Directory('${root.path}/b').createSync();
    Link('${root.path}/b/icon.png').createSync('${out.path}/Icon.png');
    final got = search(['a', 'b']);
    expect(got['a'], isNull);
    expect(got['b'], isNull);
  });

  test('a picture whose header says more than 1024 px is skipped on the host, however small the file (a decompression bomb)', () {
    const d = 'a/ios/Runner/Assets.xcassets/AppIcon.appiconset';
    put('$d/bomb.png', png(8000, 8000));
    expect(search(['a'])['a'], isNull, reason: 'the only candidate is too big: none, not a decode');
    put('$d/ok.png', png(512, 512));
    expect(search(['a'])['a'], png(512, 512), reason: 'the others still count');
  });

  test('a file name with a newline cannot forge a candidate: an outside symlink is never read', () {
    File('${root.path}/SECRET').writeAsBytesSync(png(512, 512, pad: 50));
    Directory('${root.path}/a/web/icons').createSync(recursive: true);
    Link('${root.path}/a/s.png').createSync('${root.path}/SECRET');
    // The reviewer's plant: the second line of this name reads as "a 256 px, 5 byte file at web/icons/s.png".
    File('${root.path}/a/web/icons/z.png\n256 256 5 s.png').writeAsBytesSync(png(16, 16));
    expect(search(['a'])['a'], isNull, reason: 'the forged line, the symlink and the odd name all give nothing');
    // A good icon beside them still wins, and never the secret.
    put('a/web/icons/Icon-512.png', png(300, 300));
    expect(search(['a'])['a'], png(300, 300));
    // A folder whose name carries a newline is skipped the same way.
    put('b/assets/x\ny/icon.png', png(512, 512));
    expect(search(['b'])['b'], isNull);
  });

  test('a byte budget per run: what does not fit is left for the next run', () {
    put('a/icon.png', png(512, 512, pad: 500));
    put('b/icon.png', png(512, 512, pad: 500));
    final got = search(['a', 'b'], budget: 700);
    expect(got.length, 1);
  });

  test('what a picture is: solid art is cropped to its square with no plate; a see-through glyph keeps its margin on a plate; not square is nothing', () async {
    final solid = await ProjectIcon.read(File('macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_256.png').readAsBytesSync());
    expect(solid!.plate, isFalse);
    expect(solid.side, lessThan(1), reason: 'the macOS icon\'s own margin is cropped away');
    expect(solid.side, greaterThan(0.7));
    expect(await ProjectIcon.read(onePx), isNotNull);
    expect(await ProjectIcon.read(Uint8List.fromList([1, 2, 3])), isNull);
  });

  testWidgets('the app never decodes a huge picture: its header is read first, and a big-but-allowed one is decoded at 256 px', (tester) async {
    await tester.runAsync(() async {
      expect(await ProjectIcon.read(png(8000, 8000)), isNull, reason: 'refused from the header, nothing decoded');
      // The start of an 8000 x 8000 JPEG (header and tables only): the size comes from the header, nothing is decoded.
      final jpeg = base64.decode('/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDACgcHiMeGSgjISMtKygwPGRBPDc3PHtYXUlkkYCZlo+AjIqgtObDoKrarYqMyP/L2u71////m8H////6/+b9//j/2wBDASstLTw1PHZBQXb4pYyl+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj/wAARCB9AH0ADASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwDZog==');
      final d = await ui.ImageDescriptor.encoded(await ui.ImmutableBuffer.fromUint8List(jpeg));
      expect(d.width, 8000, reason: 'the platform reads the size from the header, so the refusal is for the size, not a failed decode');
      d.dispose();
      expect(await ProjectIcon.read(jpeg), isNull);
      final rec = ui.PictureRecorder();
      Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 1000, 1000), Paint()..color = const Color(0xFF225588));
      final img = await rec.endRecording().toImage(1000, 1000);
      final big = (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      final icon = await ProjectIcon.read(big);
      expect(icon, isNotNull);
      expect(icon!.plate, isFalse);
    });
  });

  group('ProjectTile', () {
    Widget tile({bool gone = false, bool withPath = true}) => MaterialApp(
          theme: ThemeData(extensions: const [Tokens.light]),
          home: Center(child: ProjectTile('app', size: 40, gone: gone, host: withPath ? homelab : null, path: withPath ? '/code/app' : null)),
        );

    setUp(() => projectIcons.clear());

    testWidgets('the letter first, the icon when it arrives, the letter again for a project with none', (tester) async {
      var asked = 0;
      SshExec.debugConnect = (h) async => SshExec.fake((cmd) async {
            asked++;
            return '@@icon\t/code/app\n${base64.encode(onePx)}\n';
          });
      addTearDown(() => SshExec.debugConnect = null);
      await tester.pumpWidget(tile());
      expect(find.text('A'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump();
      expect(asked, 1);
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('A'), findsNothing);
      // A second tile for the same project does not ask again.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(tile());
      expect(find.byType(Image), findsOneWidget);
      expect(asked, 1);

      projectIcons.clear();
      SshExec.debugConnect = (h) async => SshExec.fake((cmd) async => '@@none\t/code/app\n');
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(tile());
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump();
      expect(find.text('A'), findsOneWidget);
    });

    testWidgets('an unreachable host keeps the letter; a tile without a host never asks', (tester) async {
      var asked = 0;
      SshExec.debugConnect = (h) async {
        asked++;
        throw const SocketException('down');
      };
      addTearDown(() => SshExec.debugConnect = null);
      await tester.pumpWidget(tile());
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump();
      expect(find.text('A'), findsOneWidget);
      projectIcons.clear();
      asked = 0;
      await tester.pumpWidget(tile(withPath: false));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      expect(asked, 0);
      expect(find.text('A'), findsOneWidget);
    });
  });
}
