import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/data/plugins.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/ui/plugin_tab.dart';
import 'package:pocket_rig/ui/theme.dart';

final host = Host(id: 'h', name: 'mini', address: '100.64.0.7', sshUser: 'me');

/// What the host's wrapper script prints: exit code, stderr tail in base64, stdout.
String framed(String out, {int code = 0, String err = ''}) => '$code\n${base64.encode(utf8.encode(err))}\n$out';

PluginTabRef ref(PluginRender render, {String? run = 'x', String? url}) {
  final tab = PluginTab(id: 't', title: 'T', on: const {PluginScreen.agent}, render: render, run: run, url: url);
  return PluginTabRef(Plugin(id: 'demo', dir: '/p/demo', tabs: [tab]), tab);
}

Future<List<String>> show(WidgetTester tester, PluginTabRef item, String Function(String) answer,
    {Map<String, String> env = const {}, void Function(BuildContext, String)? onOpenFile}) async {
  final commands = <String>[];
  SshExec.debugConnect = (_) async => SshExec.fake((c) async {
        commands.add(c);
        return answer(c);
      });
  addTearDown(() => SshExec.debugConnect = null);
  pluginWebBuilder = (_, web) => Text('WEB ${web.url ?? 'html:${web.html}'}');
  addTearDown(() => pluginWebBuilder = (context, web) => const SizedBox.shrink());
  await tester.pumpWidget(MaterialApp(
    theme: buildTheme(Tokens.light, Brightness.light),
    home: Scaffold(body: PluginTabView(key: UniqueKey(), host: host, item: item, env: env, onOpenFile: onOpenFile)),
  ));
  await tester.pump();
  await tester.pump();
  return commands;
}

void main() {
  testWidgets('markdown: the output is rendered', (tester) async {
    await show(tester, ref(PluginRender.markdown), (_) => framed('# Progress\n\n3 of 5 done'));
    expect(find.text('Progress'), findsOneWidget);
    expect(find.text('3 of 5 done'), findsOneWidget);
  });

  testWidgets('a tab you come back to shows what it printed at once, and refreshes under it (no spinner)', (tester) async {
    final item = ref(PluginRender.markdown, run: 'again');
    await show(tester, item, (_) => framed('first answer'));
    expect(find.text('first answer'), findsOneWidget);
    final slow = Completer<String>();
    SshExec.debugConnect = (_) async => SshExec.fake((c) => slow.future);
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Tokens.light, Brightness.light),
      home: Scaffold(body: PluginTabView(key: UniqueKey(), host: host, item: item, env: const {})),
    ));
    await tester.pump();
    expect(find.text('first answer'), findsOneWidget, reason: 'the last output while it runs again');
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsOneWidget, reason: 'cached output says it is being asked again');
    slow.complete(framed('second answer'));
    await tester.pump();
    await tester.pump();
    expect(find.text('second answer'), findsOneWidget);
    expect(find.text('first answer'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing, reason: 'the bar goes with the fresh answer');
  });

  testWidgets('the command gets the screen\'s environment', (tester) async {
    final cmds = await show(tester, ref(PluginRender.markdown), (_) => framed('x'),
        env: pluginEnv(host, PluginScreen.agent, project: '/w/it\'s', session: 'lead@r'));
    expect(cmds.single, contains('PR_SESSION='));
    expect(cmds.single, contains('lead@r'));
    expect(cmds.single, contains('PR_PROJECT='));
  });

  testWidgets('html: shown in a web view; empty output says nothing here yet', (tester) async {
    await show(tester, ref(PluginRender.html), (_) => framed('<h1>Hi</h1>'));
    expect(find.text('WEB html:<h1>Hi</h1>'), findsOneWidget);
    await show(tester, ref(PluginRender.html), (_) => framed(''));
    expect(find.text('Nothing here yet'), findsOneWidget);
  });

  testWidgets('files: a card per entry; a path opens in the viewer', (tester) async {
    final opened = <String>[];
    await show(
        tester,
        ref(PluginRender.files),
        (_) => framed(jsonEncode([
              {'path': '/w/docs/plan.md'},
              {'url': 'https://claude.ai/artifact/abc', 'title': 'Report'},
            ])),
        onOpenFile: (_, p) => opened.add(p));
    expect(find.text('plan.md'), findsOneWidget);
    expect(find.text('Report'), findsOneWidget);
    await tester.tap(find.text('plan.md'));
    expect(opened, ['/w/docs/plan.md']);
  });

  testWidgets('files: an artifact opens in the app (its own page on macOS, the in-app browser on a phone), another link in the browser',
      (tester) async {
    final launched = <(String, bool)>[]; // the address, and whether it stays in the app
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
      if (c.method == 'launch') launched.add((c.arguments['url'] as String, c.arguments['useSafariVC'] as bool));
      return true;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    const artifact = 'https://claude.ai/artifact/abc', other = 'https://example.com/artifact/abc';
    Future<void> cards() => show(tester, ref(PluginRender.files),
        (_) => framed(jsonEncode([{'url': artifact, 'title': 'Report'}, {'url': other, 'title': 'Elsewhere'}])));

    await cards();
    await tester.tap(find.text('Report'));
    await tester.tap(find.text('Elsewhere'));
    await tester.pump();
    expect(launched, [(artifact, true), (other, false)]);

    launched.clear();
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    await cards();
    await tester.tap(find.text('Elsewhere'));
    await tester.tap(find.text('Report'));
    await tester.pumpAndSettle();
    expect(launched, [(other, false)]);
    expect(find.text('WEB $artifact'), findsOneWidget);
    await tester.tap(find.byTooltip('Open in browser'));
    await tester.pump();
    expect(launched.last, (artifact, false));
  });

  testWidgets('files: not a list is said, an empty list is nothing here yet', (tester) async {
    await show(tester, ref(PluginRender.files), (_) => framed('hello'));
    expect(find.text('The plugin did not print a list of files.'), findsOneWidget);
    await show(tester, ref(PluginRender.files), (_) => framed('[]'));
    expect(find.text('Nothing here yet'), findsOneWidget);
  });

  testWidgets('url: {address} in what run printed opens that page; words instead of a url are shown, not a dead page', (tester) async {
    await show(tester, ref(PluginRender.url), (_) => framed('http://{address}:19432/\n'));
    expect(find.text('WEB http://100.64.0.7:19432/'), findsOneWidget);
    await show(tester, ref(PluginRender.url), (_) => framed('No plan review is open.\n'));
    expect(find.textContaining('WEB'), findsNothing);
    expect(find.text('No plan review is open.'), findsOneWidget);
  });

  testWidgets('url without run is the page itself: no command is sent', (tester) async {
    final cmds = await show(tester, ref(PluginRender.url, run: null, url: 'http://{address}:8080/'), (_) => framed(''));
    expect(cmds, isEmpty);
    expect(find.text('WEB http://100.64.0.7:8080/'), findsOneWidget);
  });

  testWidgets('a failing command shows its stderr and Retry runs it again', (tester) async {
    var n = 0;
    await show(tester, ref(PluginRender.markdown), (_) => ++n == 1 ? framed('', code: 2, err: 'caliber: not installed') : framed('ok now'));
    expect(find.text('caliber: not installed'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();
    expect(find.text('ok now'), findsOneWidget);
    expect(n, 2);
  });

  testWidgets('an unreachable host is an error in the tab', (tester) async {
    SshExec.debugConnect = (_) async => throw StateError('no route to host');
    addTearDown(() => SshExec.debugConnect = null);
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Tokens.light, Brightness.light),
      home: Scaffold(body: PluginTabView(host: host, item: ref(PluginRender.markdown), env: const {})),
    ));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('no route to host'), findsOneWidget);
  });

  test('a url tab stays on its origin: same origin loads, other links go to the browser, an html tab never navigates', () {
    final page = Uri.parse('http://100.64.0.7:19432/plan');
    PluginNav go(String to, {bool stay = true}) => pluginNavigation(page, to, stayOnOrigin: stay);
    expect(go('http://100.64.0.7:19432/other?x=1'), PluginNav.allow);
    expect(go('http://100.64.0.7:80/'), PluginNav.browser, reason: 'another port is another origin');
    expect(go('https://100.64.0.7:19432/'), PluginNav.browser, reason: 'another scheme is another origin');
    expect(go('https://example.com/'), PluginNav.browser);
    expect(go('javascript:alert(1)'), PluginNav.block);
    expect(go('file:///etc/passwd'), PluginNav.block);
    expect(go('about:blank'), PluginNav.allow);
    expect(go('http://100.64.0.7:19432/x', stay: false), PluginNav.browser, reason: 'an html page\'s http link opens in the browser');
    expect(go('https://example.com/', stay: false), PluginNav.browser);
    expect(go('javascript:alert(1)', stay: false), PluginNav.block);
    expect(go('file:///etc/passwd', stay: false), PluginNav.block);
  });

  testWidgets('html with act: the page gets a request path that runs act on the host with the screen\'s values', (tester) async {
    PluginWeb? seen;
    const tab = PluginTab(id: 't', title: 'T', on: {PluginScreen.project}, render: PluginRender.html, run: 'node p.mjs', act: 'node p.mjs act');
    final item = PluginTabRef(Plugin(id: 'demo', dir: '/p/demo', tabs: [tab]), tab);
    final commands = <String>[];
    SshExec.debugConnect = (_) async => SshExec.fake((c) async {
          commands.add(c);
          return framed(c.contains('node p.mjs act') ? '{"threads":[]}' : '<p>page</p>');
        });
    addTearDown(() => SshExec.debugConnect = null);
    pluginWebBuilder = (_, web) {
      seen = web;
      return const Text('WEB');
    };
    addTearDown(() => pluginWebBuilder = (context, web) => const SizedBox.shrink());
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Tokens.light, Brightness.light),
      home: Scaffold(body: PluginTabView(host: host, item: item, env: pluginEnv(host, PluginScreen.project, project: '/w'))),
    ));
    await tester.pump();
    await tester.pump();
    expect(seen?.onAction, isNotNull);
    final out = await tester.runAsync(() => seen!.onAction!(parsePluginAction('{"id":"r1","action":"doc","args":{"key":"k"}}')!));
    expect(out!.text, '{"threads":[]}');
    expect(commands.last, contains('PR_ACTION='));
    expect(commands.last, contains('PR_ARGS='));
    expect(commands.last, contains('PR_PROJECT='));
  });

  testWidgets('html without act: no request path', (tester) async {
    PluginWeb? seen;
    SshExec.debugConnect = (_) async => SshExec.fake((c) async => framed('<p>x</p>'));
    addTearDown(() => SshExec.debugConnect = null);
    pluginWebBuilder = (_, web) {
      seen = web;
      return const Text('WEB');
    };
    addTearDown(() => pluginWebBuilder = (context, web) => const SizedBox.shrink());
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PluginTabView(host: host, item: ref(PluginRender.html), env: const {}))));
    await tester.pump();
    await tester.pump();
    expect(seen?.html, '<p>x</p>');
    expect(seen?.onAction, isNull);
  });

  test('a page message: answered with the output; nonsense with an id is told so; past the limit is busy', () async {
    final inFlight = ValueNotifier(0);
    final ok = await answerPluginMessage('{"id":"a","action":"doc"}', (a) async => PluginOutput(text: 'got ${a.name}'), inFlight);
    expect(ok, contains('"id":"a","ok":true,"text":"got doc"'));
    expect(await answerPluginMessage('{"id":"b","action":"rm -rf"}', (a) async => throw StateError('ran'), inFlight),
        contains('"id":"b","ok":false,"error":"The app did not understand the request."'));
    expect(await answerPluginMessage('junk', (a) async => throw StateError('ran'), inFlight), isNull);
    expect(await answerPluginMessage('{"id":"c","action":"doc"}', (a) async => throw StateError('boom'), inFlight), contains('"ok":false'));
    expect(inFlight.value, 0);
    final gate = Completer<void>();
    final running = [
      for (var i = 0; i < pluginActionsInFlight; i++)
        answerPluginMessage('{"id":"r$i","action":"doc"}', (a) async {
          await gate.future;
          return const PluginOutput(text: 'x');
        }, inFlight)
    ];
    expect(inFlight.value, pluginActionsInFlight);
    expect(await answerPluginMessage('{"id":"z","action":"doc"}', (a) async => const PluginOutput(), inFlight), contains('Busy, try again.'));
    gate.complete();
    await Future.wait(running);
    expect(inFlight.value, 0);
  });
}
