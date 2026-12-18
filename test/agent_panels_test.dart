import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/chat_cache.dart';
import 'package:pocket_rig/data/plugins.dart';
import 'package:pocket_rig/models.dart' show Seat;
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/ui/agent_panels.dart';
import 'package:pocket_rig/ui/agent_panels_sheet.dart' show PanelsStrip;
import 'package:pocket_rig/ui/chat/session_pills.dart' show chatTextGutter;
import 'package:pocket_rig/ui/agent_view_switch.dart';
import 'package:pocket_rig/ui/artifact_viewer.dart' show ArtifactViewer, groundIfUnstyled, withDarkScheme;
import 'package:pocket_rig/main.dart' show AppScope;
import 'package:pocket_rig/ui/chat/media_view.dart' show MediaViewer;
import 'package:pocket_rig/ui/theme.dart' show Tokens, buildTheme;

import 'golden/fixtures.dart';

String _line(String type, List<Map<String, Object?>> content, String at) => jsonEncode({
      'type': type,
      'uuid': '$type$at',
      'timestamp': at,
      'cwd': '/w',
      'message': {'id': 'm$at', 'content': content},
    });

/// The cache's media for one chat, as a plain stream: drift's live query leaves timers a widget test can't drain.
class _Cache extends ChatCache {
  _Cache(this.media) : super(NativeDatabase.memory());
  final List<RigMedia> media;
  String? asked;
  @override
  Stream<List<RigMedia>> watchChatMedia(String hostId, String key) {
    asked = '$hostId/$key';
    return Stream.multi((c) => c..add(media)..close()); // listened to again when the dock comes back
  }
}

void main() {
  test('a page with no background of its own is painted with the app\'s ground, by a script that leaves styled pages alone', () {
    final js = groundIfUnstyled(const Color(0xFF282C33));
    expect(js, contains("style.background='#282c33'"));
    expect(js, contains('if(t(document.documentElement)&&t(document.body))'), reason: 'only when both are transparent');
  });

  test('a dark HTML preview defaults to a dark page: the colour scheme goes first in the head, wherever the page starts', () {
    const meta = '<meta name="color-scheme" content="dark">';
    expect(withDarkScheme('<!doctype html><html><head><title>x</title></head><body>a</body></html>'),
        '<!doctype html><html><head>$meta<title>x</title></head><body>a</body></html>');
    expect(withDarkScheme('<HTML lang="en"><body>a</body></HTML>'), '<HTML lang="en"><head>$meta</head><body>a</body></HTML>');
    expect(withDarkScheme('<!DOCTYPE html>\n<p>a</p>'), '<!DOCTYPE html>$meta\n<p>a</p>', reason: 'after the doctype, which must stay first');
    expect(withDarkScheme('<p>a</p>'), '$meta<p>a</p>');
  });

  test('an Artifact call\'s claude.ai link counts once (the artifacts.mjs rule); another tool\'s link and a failed call count none',
      () async {
    final c = ChatCache(NativeDatabase.memory());
    addTearDown(c.close);
    Map<String, Object?> call(String id, String name, [Map<String, Object?> input = const {'file_path': '/w/page.html'}]) =>
        {'type': 'tool_use', 'id': id, 'name': name, 'input': input};
    Map<String, Object?> result(String id, String text, {bool error = false}) =>
        {'type': 'tool_result', 'tool_use_id': id, 'is_error': error, 'content': [{'type': 'text', 'text': text}]};
    const url = 'https://claude.ai/code/artifact/abc-123', other = 'https://claude.ai/artifact/zzz-9';
    await c.restart('h', 'r1/lead', '/a');
    await c.append('h', 'r1/lead', '/a', 0, 10, false, [
      _line('assistant', [call('a1', 'Artifact')], '2026-11-12T10:00:00Z'),
      _line('user', [result('a1', 'Published: $url (private)')], '2026-11-12T10:00:01Z'),
      // The same artifact published again: still one.
      _line('assistant', [call('a2', 'Artifact')], '2026-11-12T10:01:00Z'),
      _line('user', [result('a2', 'Updated $url')], '2026-11-12T10:01:01Z'),
      // A link in another tool's output (a grep, a read): not an artifact it published.
      _line('assistant', [call('b1', 'Bash')], '2026-11-12T10:02:00Z'),
      _line('user', [result('b1', 'see $other')], '2026-11-12T10:02:01Z'),
      // The Artifact tool's and the server's other calls only read or list: not published here either.
      _line('assistant', [call('c1', 'Artifact', {'action': 'quickstart'}), call('c2', 'mcp__claude-artifacts__read_artifact', {'slug': 'x'})],
          '2026-11-12T10:02:30Z'),
      _line('user', [result('c1', 'start from $other'), result('c2', '{"url":"$other"}')], '2026-11-12T10:02:31Z'),
      // A failed Artifact call.
      _line('assistant', [call('a3', 'Artifact')], '2026-11-12T10:03:00Z'),
      _line('user', [result('a3', 'Refused: $other', error: true)], '2026-11-12T10:03:01Z'),
      // A call whose result comes in the next batch.
      _line('assistant', [call('a4', 'Artifact')], '2026-11-12T10:04:00Z'),
    ]);
    var got = await c.watchChatMedia('h', 'r1/lead').first;
    expect([for (final m in got) if (m.kind == 'artifact') m.ref], [url], reason: 'no pending call, no other link');
    await c.append('h', 'r1/lead', '/a', 10, 20, false, [
      _line('user', [result('a4', 'Published: $other')], '2026-11-12T10:04:01Z'),
    ]);
    got = await c.watchChatMedia('h', 'r1/lead').first;
    expect([for (final m in got) if (m.kind == 'artifact') m.ref], [other, url], reason: 'the result finds its call from an earlier batch');
    expect(AgentMediaCounts.countsOf(got).artifacts, 2);
    // The claude-artifacts server's publish counts the same.
    const served = 'https://claude.ai/artifact/srv-1';
    await c.append('h', 'r1/lead', '/a', 20, 30, false, [
      _line('assistant', [call('p1', 'mcp__claude-artifacts__publish_files', {'title': 'Plan'})], '2026-11-12T10:05:00Z'),
      _line('user', [result('p1', '{"title":"Plan","url":"$served"}')], '2026-11-12T10:05:01Z'),
    ]);
    got = await c.watchChatMedia('h', 'r1/lead').first;
    expect([for (final m in got) if (m.kind == 'artifact') m.ref], [served, other, url]);
  });

  test('an agent\'s panels list the images its tools touched and the files it wrote, not prose mentions', () async {
    final c = ChatCache(NativeDatabase.memory());
    addTearDown(c.close);
    await c.restart('h', 'r1/lead', '/a');
    await c.append('h', 'r1/lead', '/a', 0, 10, false, [
      _line(
          'assistant',
          [
            {
              'type': 'tool_use',
              'id': 't1',
              'name': 'Read',
              'input': {'file_path': '/w/shot.png'}
            }
          ],
          '2026-11-12T10:00:00Z'),
      _line(
          'assistant',
          [
            {
              'type': 'tool_use',
              'id': 't2',
              'name': 'Edit',
              'input': {'file_path': '/w/lib/a.dart', 'old_string': 'a', 'new_string': 'b'}
            }
          ],
          '2026-11-12T10:01:00Z'),
      _line(
          'assistant',
          [
            {'type': 'text', 'text': 'Maybe compare it with old.png later.'}
          ],
          '2026-11-12T10:02:00Z'),
    ]);
    await c.restart('h', 'r1/lead2', '/b');
    await c.append('h', 'r1/lead2', '/b', 0, 10, false, [
      _line(
          'assistant',
          [
            {
              'type': 'tool_use',
              'id': 't3',
              'name': 'Read',
              'input': {'file_path': '/w/other.png'}
            }
          ],
          '2026-11-12T10:03:00Z'),
    ]);
    final got = await c.watchChatMedia('h', 'r1/lead').first;
    expect([for (final m in got) (m.kind, m.ref)], [('file', '/w/lib/a.dart'), ('image', '/w/shot.png')]);
  });

  test('the real media stream can be listened to again after its listener is cancelled (the dock unmounts it while hidden)', () async {
    final c = ChatCache(NativeDatabase.memory());
    addTearDown(c.close);
    await c.restart('h', 'r1/lead', '/a');
    final stream = c.watchChatMedia('h', 'r1/lead');
    expect(await stream.first, isEmpty);
    expect(await stream.first, isEmpty);
  });

  test('an image named in prose and then read is counted; one only listed in a tool\'s output is not', () async {
    final c = ChatCache(NativeDatabase.memory());
    addTearDown(c.close);
    await c.restart('h', 'r1/lead', '/a');
    await c.append('h', 'r1/lead', '/a', 0, 10, false, [
      _line(
          'assistant',
          [
            {'type': 'text', 'text': 'Let me look at /w/shot.png.'},
            {
              'type': 'tool_use',
              'id': 't1',
              'name': 'Read',
              'input': {'file_path': '/w/shot.png'}
            },
            {
              'type': 'tool_use',
              'id': 't2',
              'name': 'Bash',
              'input': {'command': 'ls test/golden'}
            },
          ],
          '2026-11-12T10:00:00Z'),
      _line(
          'user',
          [
            {'type': 'tool_result', 'tool_use_id': 't2', 'content': '/w/golden/a.png\n/w/golden/b.png'}
          ],
          '2026-11-12T10:00:01Z'),
    ]);
    final got = await c.watchChatMedia('h', 'r1/lead').first;
    expect([for (final m in got) m.ref], ['/w/shot.png']);
  });

  group('the dock and the tile counts', () {
    late _Cache cache;
    setUp(() async {
      agentPanels.value = const PanelLayout();
      agentDockTab.value = DockTab.info;
      agentPanelsNarrow.value = false;
      agentPanelsPeek.value = false;
      agentPanelsFile = () async => null;
    });
    tearDown(() async {
      SshExec.debugConnect = null;
      chatCache = null;
      await cache.close();
    });

    Future<void> pump(WidgetTester tester, Widget child) async {
      final store = await installFakes();
      final now = DateTime.now();
      final key = chatKey(seatFromFixture('r-conveyor', 'lead'));
      chatCache = cache = _Cache([
        RigMedia('file', '/w/c.dart', null, now, key),
        RigMedia('image', '/w/b.png', null, now, key),
        RigMedia('image', '/w/a.png', null, now, key),
      ]);
      // Thumbnails stay placeholders: no host to download from.
      SshExec.debugConnect = (_) async => throw StateError('no route to host');
      await tester.pumpWidget(MaterialApp(home: phone(store, Scaffold(body: child))));
      await tester.pump();
      expect(cache.asked, '${store.active!.id}/$key');
    }

    testWidgets('a tile shows how many images and files, each opening its tab; nothing at zero', (tester) async {
      cache = _Cache(const []); // the group's tearDown closes it
      final now = DateTime.now();
      final counts = AgentMediaCounts.countsOf([
        RigMedia('file', '/w/c.dart', null, now, 'k'),
        RigMedia('image', '/w/b.png', null, now, 'k'),
        RigMedia('video', '/w/a.mp4', null, now, 'k'),
        RigMedia('artifact', 'https://claude.ai/artifact/a', null, now, 'k'),
      ]);
      expect(counts, (images: 2, files: 1, artifacts: 1), reason: 'counted as the dock\'s Images and Files tabs count');
      final opened = <DockTab>[];
      // The tile owns the stream (one per tile); the counts are a plain view of it.
      await tester.pumpWidget(MaterialApp(theme: buildTheme(Tokens.dark, Brightness.dark), home: Scaffold(body: Center(child: AgentMediaCounts(
          images: counts.images, files: counts.files, artifacts: counts.artifacts, artifactsTab: DockTab.plugin('artifacts/list'), onOpen: opened.add)))));
      expect(find.bySemanticsLabel('2 images'), findsOneWidget);
      expect(find.bySemanticsLabel('1 file changed'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('2 images'));
      await tester.tap(find.bySemanticsLabel('1 file changed'));
      await tester.tap(find.bySemanticsLabel('1 artifact'));
      expect(opened, [DockTab.images, DockTab.files, DockTab.plugin('artifacts/list')]);
      // No artifacts plugin tab on the host: no artifacts count, nothing to open.
      await tester.pumpWidget(MaterialApp(
          theme: buildTheme(Tokens.dark, Brightness.dark),
          home: Scaffold(body: Center(child: AgentMediaCounts(images: 0, files: 0, artifacts: 3, onOpen: opened.add)))));
      expect(find.bySemanticsLabel('3 artifacts'), findsNothing);
      await tester.pumpWidget(MaterialApp(theme: buildTheme(Tokens.dark, Brightness.dark), home: Scaffold(body: Center(child: AgentMediaCounts(images: 0, files: 0, onOpen: opened.add)))));
      expect(find.byType(Icon), findsNothing, reason: 'no 0 counts');
      expect(AgentMediaCounts.widthOf(0, 0), 0);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('a dock item opens in the main area beside the open dock; closing it brings back the same child, still mounted',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await pump(tester, PanelPreviewHost(seat: seatFromFixture('r-conveyor', 'lead'), focus: focus, child: Focus(focusNode: focus, autofocus: true, child: const _Live())));
      expect(focus.hasFocus, isTrue);
      final live = tester.state(find.byType(_Live));
      final mainRight = tester.getTopRight(find.byType(_Live)).dx;
      for (final (tab, item, shown) in [('Files 1', 'c.dart', ArtifactViewer), ('Images 2', 'a.png', MediaViewer)]) {
        // A person with a mouse reaches a tab past the edge with the chevron (a wheel does not scroll sideways).
        final strip = find.ancestor(of: find.text(tab), matching: find.byType(SingleChildScrollView)).first;
        for (var i = 0; i < 6 && find.byKey(const ValueKey('tabs-more-after')).evaluate().isNotEmpty && tester.getCenter(find.text(tab)).dx > tester.getRect(strip).right - 44; i++) {
          await tester.tap(find.byKey(const ValueKey('tabs-more-after')));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text(tab));
        await tester.pump();
        await tester.tap(find.text(item));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(shown), findsOneWidget, reason: '$item opens');
        expect(find.text(tab), findsOneWidget, reason: 'the dock stays open beside it');
        expect(tester.getTopRight(find.byType(shown)).dx, mainRight, reason: 'in the main area, not over the dock');
        expect(find.byType(_Live, skipOffstage: false), findsOneWidget, reason: 'the live child stays mounted');
        expect(focus.hasFocus, isFalse, reason: 'the hidden child takes no keys');
        expect(find.byTooltip('Back'), findsNothing, reason: 'the screen\'s header has the Back: the preview shows no second arrow');
        await Navigator.of(tester.element(find.byType(PanelPreviewHost))).maybePop(); // the header's Back
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        expect(find.byType(shown), findsNothing, reason: 'Back closes it');
        expect(focus.hasFocus, isTrue, reason: 'typing goes on without a click');
        expect(tester.state(find.byType(_Live)), same(live), reason: 'the same live child, not a rebuilt one');
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('Back with a preview open closes only the preview; the screen goes on the next Back; a preview does not outlive its dock',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final seat = seatFromFixture('r-conveyor', 'lead');
      await pump(tester, PanelPreviewHost(seat: seat, child: const _Live())); // sets up the cache
      // A real route under a real navigator (the pump's pages ignore a pop), as the screen is on the Mac.
      final store = AppScope.of(tester.element(find.byType(PanelPreviewHost)));
      await tester.pumpWidget(AppScope(
          store: store,
          child: MaterialApp(theme: buildTheme(Tokens.light, Brightness.light), home: const SizedBox())));
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      nav.push(MaterialPageRoute<void>(builder: (_) => Scaffold(body: PanelPreviewHost(seat: seat, child: const _Live()))));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Files 1'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('c.dart'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(ArtifactViewer), findsOneWidget);
      await nav.maybePop();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(find.byType(ArtifactViewer), findsNothing, reason: 'Back closed the preview');
      expect(find.byType(PanelPreviewHost), findsOneWidget, reason: 'and kept the screen');
      await nav.maybePop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(PanelPreviewHost), findsNothing, reason: 'the next Back leaves the screen');

      // A tile that shrinks loses its dock, and the preview with it.
      Widget host(Seat? s) => MaterialApp(home: phone(store, Scaffold(body: PanelPreviewHost(seat: s, child: const _Live()))));
      await tester.pumpWidget(host(seat));
      await tester.pump();
      await tester.tap(find.text('Files 1'));
      await tester.pump();
      await tester.tap(find.text('c.dart'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(ArtifactViewer), findsOneWidget);
      await tester.pumpWidget(host(null));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(ArtifactViewer), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('with no header Back the preview keeps one arrow, and Escape or that arrow closes only the preview', (tester) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final seat = seatFromFixture('r-conveyor', 'lead');
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await pump(tester, PanelPreviewHost(seat: seat, child: const _Live())); // sets up the cache
      final store = AppScope.of(tester.element(find.byType(PanelPreviewHost)));
      Future<void> show() async {
        await tester.pumpWidget(AppScope(
            store: store,
            child: MaterialApp(
                theme: buildTheme(Tokens.light, Brightness.light),
                home: Scaffold(body: PanelPreviewHost(seat: seat, focus: focus, child: Focus(focusNode: focus, autofocus: true, child: const _Live()))))));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(find.text('Files 1'));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text('c.dart'));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(ArtifactViewer), findsOneWidget);
      }

      await show();
      expect(find.byTooltip('Back'), findsOneWidget, reason: 'one arrow, so the preview can be closed');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(find.byType(ArtifactViewer), findsNothing, reason: 'Escape closes it');
      expect(find.byType(PanelPreviewHost), findsOneWidget);
      expect(focus.hasFocus, isTrue);
      await show();
      await tester.tap(find.byTooltip('Back'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(find.byType(ArtifactViewer), findsNothing, reason: 'the arrow closes it');
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('the screen says whether its header has a Back: when it says no the preview keeps one arrow even where the route can pop',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final seat = seatFromFixture('r-conveyor', 'lead');
      await pump(tester, PanelPreviewHost(seat: seat, child: const _Live())); // sets up the cache
      final store = AppScope.of(tester.element(find.byType(PanelPreviewHost)));
      Future<void> open(bool headerBack) async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(AppScope(
            store: store,
            child: MaterialApp(
                theme: buildTheme(Tokens.light, Brightness.light),
                // A route under the screen: the navigator can pop (as in the Mac's shell).
                home: const SizedBox())));
        final nav = tester.state<NavigatorState>(find.byType(Navigator));
        nav.push(MaterialPageRoute<void>(
            builder: (_) => Scaffold(body: PanelPreviewHost(seat: seat, headerBack: headerBack, child: const _Live()))));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.tap(find.text('Files 1'));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text('c.dart'));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(ArtifactViewer), findsOneWidget);
      }

      await open(false);
      expect(find.byTooltip('Back'), findsOneWidget, reason: 'its header has none: the preview\'s arrow is the only one');
      await open(true);
      expect(find.byTooltip('Back'), findsNothing, reason: 'its header has one');
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('a host that follows another agent (the chat\'s pager) shows that agent\'s dock and drops the first one\'s preview', (tester) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final lead = seatFromFixture('r-conveyor', 'lead');
      final review = seatFromFixture('r-conveyor', 'review');
      await pump(tester, PanelPreviewHost(seat: lead, child: const _Live()));
      final store = AppScope.of(tester.element(find.byType(PanelPreviewHost)));
      Widget host(Seat s) => AppScope(
          store: store,
          child: MaterialApp(theme: buildTheme(Tokens.light, Brightness.light), home: Scaffold(body: PanelPreviewHost(seat: s, child: const _Live()))));
      await tester.pumpWidget(host(lead));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('Files 1'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('c.dart'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(ArtifactViewer), findsOneWidget);
      await tester.pumpWidget(host(review));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(ArtifactViewer), findsNothing, reason: 'the first agent\'s file is not the second\'s preview');
      expect(tester.widget<AgentPanelDock>(find.byType(AgentPanelDock)).seat.logicalId, 'review');
      await tester.pumpWidget(const SizedBox.shrink());
    });

    /// A plugin on the active host with a Markdown tab on the agent screen, found already.
    Plugin caliber() => parsePlugin('/p/caliber', jsonEncode({
          'id': 'caliber',
          'name': 'Caliber',
          'tabs': [
            {'id': 'progress', 'title': 'Progress', 'on': ['agent'], 'render': 'markdown', 'run': 'caliber status'},
            {'id': 'rigonly', 'title': 'Rig only', 'on': ['rig'], 'render': 'markdown', 'run': 'x'},
          ],
        }));

    testWidgets('the dock lists a plugin\'s tab after Images, runs it when opened, and drops it when the plugin is off', (tester) async {
      tester.view.physicalSize = const Size(1000, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(pluginStore.clear);
      // Wide enough for every tab: Info, Questions, Files and Images fill the default 320, and the strip scrolls past them.
      agentPanels.value = const PanelLayout(width: 600);
      addTearDown(() => agentPanels.value = const PanelLayout());
      await pump(tester, Row(children: [const Spacer(), AgentPanelDock(seat: seatFromFixture('r-conveyor', 'lead'))]));
      final host = AppScope.read(tester.element(find.byType(AgentPanelDock))).active!;
      final commands = <String>[];
      SshExec.debugConnect = (_) async => SshExec.fake((c) async {
            commands.add(c);
            return '0\n${base64.encode(utf8.encode(''))}\n# 3 of 5 done';
          });
      pluginStore.seed(host, [caliber()]);
      await tester.pump();
      expect(find.text('Progress'), findsOneWidget);
      expect(find.text('Rig only'), findsNothing, reason: 'a rig tab is not an agent tab');
      expect(commands, isEmpty, reason: 'nothing runs until its tab is opened');
      final tabs = [for (final t in ['Info', 'Files 1', 'Images 2', 'Progress']) tester.getTopLeft(find.text(t)).dx];
      expect(tabs, [...tabs]..sort(), reason: 'plugin tabs follow the built-in ones');

      await tester.tap(find.text('Progress'));
      await tester.pump();
      await tester.pump();
      expect(find.text('3 of 5 done'), findsOneWidget);
      expect(commands.where((c) => c.contains('caliber status')), hasLength(1));
      expect(commands.single, contains('PR_SESSION='));

      addTearDown(() => host.pluginsOff = {}); // the fixture's host is shared by later tests
      host.pluginsOff = {'caliber'};
      pluginStore.seed(host, [caliber()]);
      await tester.pump();
      expect(find.text('Progress'), findsNothing);
      expect(find.text('Running here'), findsOneWidget, reason: 'its open tab falls back to Info');
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('the dock is tabs: Info first, then Files and Images with their counts; it drags wider and hides',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pump(tester, Row(children: [const Spacer(), AgentPanelDock(seat: seatFromFixture('r-conveyor', 'lead'))]));
      for (final t in ['Info', 'Files 1', 'Images 2']) {
        expect(find.text(t), findsOneWidget, reason: t);
      }
      expect(find.text('Running here'), findsOneWidget, reason: 'Info is the first tab');
      expect(find.text('c.dart'), findsNothing, reason: 'only the open tab is built');

      await tester.tap(find.text('Files 1'));
      await tester.pump();
      expect(find.text('c.dart'), findsOneWidget);

      // The dock's left edge drags it wider; the width is kept.
      final left = tester.getTopLeft(find.byType(AgentPanelDock));
      await tester.dragFrom(left + const Offset(2, 200), const Offset(-80, 0));
      await tester.pump();
      expect(agentPanels.value.width, 400);
      expect(tester.getSize(find.byType(AgentPanelDock)).width, 400);

      // The header's Info button closes it from its Info tab.
      setAgentPanels(agentPanels.value.copyWith(open: false));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Files 1'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    group('the dock hides itself when the window is too narrow for it and the content', () {
      Future<void> open(WidgetTester tester, double width) async {
        tester.view.physicalSize = Size(width, 700);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        agentPanelsNarrow.value = false;
        agentPanelsPeek.value = false;
        await pump(tester, Column(children: [
          const AgentInfoButton(),
          Expanded(child: PanelPreviewHost(seat: seatFromFixture('r-conveyor', 'lead'), child: const _Live())),
        ]));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
      }

      Future<void> resize(WidgetTester tester, double width) async {
        tester.view.physicalSize = Size(width, 700);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
      }

      final dock = find.text('Files 1');

      testWidgets('narrow hides it and keeps the saved open; widening shows it again as it was', (tester) async {
        await open(tester, 1200);
        expect(dock, findsOneWidget);
        await resize(tester, agentMainMinWidth + 320 - 1);
        expect(dock, findsNothing, reason: 'less than the content needs beside it');
        expect(agentPanels.value.open, isTrue, reason: 'a layout decision, not the person\'s choice');
        expect(agentPanels.value.width, 320);
        await resize(tester, agentMainMinWidth + 320);
        expect(dock, findsOneWidget, reason: 'exactly enough room');
        await tester.pumpWidget(const SizedBox.shrink());
      });

      testWidgets('Info while narrow opens it over the content, saves nothing, and widening ends the peek', (tester) async {
        await open(tester, 700);
        expect(dock, findsNothing);
        await tester.tap(find.byTooltip('Info'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(dock, findsOneWidget);
        expect(tester.getRect(find.byWidgetPredicate((w) => w is AgentPanelDock && w.shown == true)).right, 700, reason: 'over the content\'s right edge');
        expect(agentPanels.value.open, isTrue, reason: 'the saved choice is untouched');
        await tester.tap(find.byTooltip('Info'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(dock, findsNothing, reason: 'the same button closes the peek');
        expect(agentPanels.value.open, isTrue);
        await tester.tap(find.byTooltip('Info'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        await resize(tester, 1200);
        expect(dock, findsOneWidget, reason: 'wide again: the saved open shows it, beside the content');
        expect(agentPanelsPeek.value, isFalse);
        await tester.pumpWidget(const SizedBox.shrink());
      });

      testWidgets('a dock the person closed stays closed after widening', (tester) async {
        await open(tester, 1200);
        await tester.tap(find.byTooltip('Info'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(agentPanels.value.open, isFalse);
        await resize(tester, 700);
        await resize(tester, 1200);
        expect(dock, findsNothing);
        expect(agentPanels.value.open, isFalse);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    });

    group('the chips (PanelsStrip) on the Mac', () {
      final lead = seatFromFixture('r-conveyor', 'lead');
      Future<void> open(WidgetTester tester, double width) async {
        isDesktop = true;
        addTearDown(() => isDesktop = false);
        tester.view.physicalSize = Size(width, 700);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await pump(tester, Column(children: [
          const AgentInfoButton(),
          Expanded(child: PanelPreviewHost(seat: lead, child: Column(children: [const Spacer(), PanelsStrip(seat: lead)]))),
        ]));
        await tester.pump();
        await tester.pump();
      }

      testWidgets('with the dock showing, each chip opens its tab; they start at the left gutter', (tester) async {
        await open(tester, 1200);
        final chip = find.bySemanticsLabel('1 file');
        expect(tester.getRect(chip).left, chatTextGutter, reason: 'left-aligned, the Mac chat\'s text gutter');
        await tester.tap(chip);
        await tester.pump();
        expect(agentDockTab.value, DockTab.files);
        expect(find.text('c.dart'), findsOneWidget, reason: 'the dock\'s Files list');
        await tester.tap(find.bySemanticsLabel('2 images & videos'));
        await tester.pump();
        expect(agentDockTab.value, DockTab.images);
        expect(find.byType(BottomSheet), findsNothing, reason: 'the dock is the way in, not the sheet');
        await tester.pumpWidget(const SizedBox.shrink());
      });

      testWidgets('on a window too narrow for the dock a chip opens it over the content, at the tab, saving nothing', (tester) async {
        await open(tester, 700);
        expect(find.text('Files 1'), findsNothing);
        await tester.tap(find.bySemanticsLabel('2 images & videos'));
        await tester.pump();
        await tester.pump();
        expect(agentPanelsPeek.value, isTrue);
        expect(find.byType(BottomSheet), findsNothing);
        expect(find.text('Files 1'), findsOneWidget);
        expect(agentDockTab.value, DockTab.images);
        expect(agentPanels.value.open, isTrue, reason: 'the saved choice is untouched');
        await tester.pumpWidget(const SizedBox.shrink());
      });

      testWidgets('with the dock closed by hand a chip opens it at its tab (no sheet); open on that tab already, it stays', (tester) async {
        agentPanels.value = const PanelLayout(open: false);
        await open(tester, 1200);
        expect(find.text('Files 1'), findsNothing);
        await tester.tap(find.bySemanticsLabel('2 images & videos'));
        await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), findsNothing);
        expect(find.text('Images 2'), findsOneWidget, reason: 'the dock is open');
        expect(agentDockTab.value, DockTab.images);
        expect(agentPanels.value.open, isTrue);
        await tester.tap(find.bySemanticsLabel('2 images & videos'));
        await tester.pump();
        expect(find.text('Images 2'), findsOneWidget, reason: 'a second click leaves it there');
        expect(agentDockTab.value, DockTab.images);
        await tester.pumpWidget(const SizedBox.shrink());
      });

      testWidgets('the header has Info and no panels toggle; Info opens the Info tab, switches to it from another, and closes it', (tester) async {
        await open(tester, 1200);
        expect(find.byTooltip('Show panels'), findsNothing);
        expect(find.byTooltip('Hide panels'), findsNothing);
        await tester.tap(find.bySemanticsLabel('1 file'));
        await tester.pump();
        expect(agentDockTab.value, DockTab.files);
        await tester.tap(find.byTooltip('Info'));
        await tester.pump();
        expect(agentDockTab.value, DockTab.info, reason: 'open on another tab: switches to Info');
        expect(agentPanels.value.open, isTrue);
        await tester.tap(find.byTooltip('Info'));
        await tester.pump();
        expect(agentPanels.value.open, isFalse, reason: 'on Info: closes');
        await tester.tap(find.byTooltip('Info'));
        await tester.pump();
        expect(agentPanels.value.open, isTrue);
        expect(agentDockTab.value, DockTab.info);
        await tester.pumpWidget(const SizedBox.shrink());
      });

      testWidgets('the phone is unchanged: a chip opens the sheet, never a dock', (tester) async {
        await pump(tester, Column(children: [const Spacer(), PanelsStrip(seat: lead)]));
        await tester.tap(find.bySemanticsLabel('2 images & videos'));
        await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), findsOneWidget);
        expect(agentDockTab.value, DockTab.info);
        await tester.pumpWidget(const SizedBox.shrink());
      });

      testWidgets('the phone\'s sheet ends with the same plugin tabs and runs one when it is opened', (tester) async {
        addTearDown(pluginStore.clear);
        await pump(tester, Column(children: [const Spacer(), PanelsStrip(seat: lead)]));
        final host = AppScope.read(tester.element(find.byType(PanelsStrip))).active!;
        pluginStore.seed(host, [caliber()]);
        final commands = <String>[];
        SshExec.debugConnect = (_) async => SshExec.fake((c) async {
              commands.add(c);
              return '0\n${base64.encode(utf8.encode(''))}\nall green';
            });
        await tester.tap(find.bySemanticsLabel('2 images & videos'));
        await tester.pumpAndSettle();
        final tabs = [for (final t in ['Files 1', 'Images 2', 'Subagents 0', 'Shells 0', 'Progress']) tester.getTopLeft(find.text(t)).dx];
        expect(tabs, [...tabs]..sort(), reason: 'built-in tabs, then plugins');
        expect(commands.where((c) => c.contains('caliber status')), isEmpty, reason: 'nothing runs until its tab is opened');
        await tester.tap(find.text('Progress'));
        await tester.pump();
        await tester.pump();
        expect(find.text('all green'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    });
  });

  test('a saved layout reads back; an old file with panel orders still loads', () {
    final l = PanelLayout.fromJson(jsonDecode(jsonEncode(const PanelLayout(open: false, width: 500).toJson())) as Map<String, dynamic>);
    expect(l.open, isFalse);
    expect(l.width, 500);
    expect(PanelLayout.fromJson({'width': 5}).width, PanelLayout.minWidth, reason: 'never dragged out of reach');
    expect(PanelLayout.fromJson({'order': ['images'], 'folded': ['files'], 'known': ['images']}).open, isTrue);
  });

  test('Files lists every file the agent wrote, documents and pages too', () {
    final t = DateTime(2026);
    RigMedia f(String path) => RigMedia('file', path, null, t, 'k');
    final all = [f('/w/a.md'), f('/w/b.html'), f('/w/c.dart'), RigMedia('image', '/w/i.png', null, t, 'k')];
    expect(filesOf(all).map((m) => m.ref), ['/w/a.md', '/w/b.html', '/w/c.dart']);
  });

  testWidgets('the switch is one button to the other view; a missing view dims it and goes nowhere', (tester) async {
    final went = <AgentView>[];
    await tester.pumpWidget(MaterialApp(
        home: Center(child: AgentViewSwitch(showing: AgentView.terminal, onChanged: went.add))));
    expect(find.text('Terminal'), findsNothing);
    await tester.tap(find.text('Switch to chat'));
    expect(went, [AgentView.chat]);
    await tester.pumpWidget(MaterialApp(
        home: Center(
            child: AgentViewSwitch(
                showing: AgentView.chat, views: const AgentViews(terminalWhy: 'No tmux session'), onChanged: went.add))));
    await tester.tap(find.text('Switch to terminal'), warnIfMissed: false);
    expect(went, [AgentView.chat], reason: 'unavailable: nothing happens');
  });
}

/// Stands for the terminal: a child whose state must survive a preview opening over it.
class _Live extends StatefulWidget {
  const _Live();
  @override
  State<_Live> createState() => _LiveState();
}

class _LiveState extends State<_Live> {
  @override
  Widget build(BuildContext context) => const ColoredBox(color: Colors.black, child: SizedBox.expand());
}
