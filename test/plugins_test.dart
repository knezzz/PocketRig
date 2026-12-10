import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/plugins.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';

Map<String, Object?> _tab({Object? on = const ['agent'], Object? render = 'markdown', Object? run = 'echo hi', String id = 'main'}) =>
    {'id': id, 'title': 'Main', 'on': on, 'render': render, if (run != null) 'run': run};

String _manifest({String id = 'demo', Object? tabs, Object? name = 'Demo'}) =>
    jsonEncode({'id': id, 'name': name, 'version': '1', 'tabs': tabs ?? [_tab()]});

final host = Host(id: 'h', name: 'mini', address: '100.64.0.7', sshUser: 'me');

void main() {
  group('manifest', () {
    test('a good manifest gives its tabs', () {
      final p = parsePlugin('/home/me/.config/pocketrig/plugins/demo', _manifest(tabs: [
        _tab(on: ['agent', 'rig'], render: 'files'),
        _tab(id: 'page', on: ['host'], render: 'url', run: null)..['url'] = 'http://{address}:1/',
      ]));
      expect(p.broken, isFalse, reason: p.problem);
      expect(p.title, 'Demo');
      expect(p.tabs.map((t) => t.id), ['main', 'page']);
      expect(p.tabs.first.on, {PluginScreen.agent, PluginScreen.rig});
      expect(p.tabs.first.render, PluginRender.files);
      expect(p.tabs.last.run, isNull);
    });

    test('a bad manifest is a broken plugin that says why, never an exception', () {
      for (final (text, why) in <(String, String)>[
        ('{nope', 'not valid JSON'),
        ('[]', 'not an object'),
        (_manifest(id: 'Bad Id'), 'id'),
        (_manifest(id: 'other'), 'folder name'),
        (_manifest(name: ''), 'name'),
        (_manifest(tabs: []), 'tabs'),
        (_manifest(tabs: ['x']), 'not an object'),
        (_manifest(tabs: [_tab(on: ['phone'])]), 'unknown screen "phone"'),
        (_manifest(tabs: [_tab(on: [])]), 'on is missing'),
        (_manifest(tabs: [_tab(render: 'pdf')]), 'unknown render "pdf"'),
        (_manifest(tabs: [_tab(render: null)]), 'unknown render'),
        (_manifest(tabs: [_tab(run: null)]), 'run is missing'),
        (_manifest(tabs: [_tab(), _tab()]), 'used twice'),
        (_manifest(tabs: [_tab()..remove('title')]), 'title'),
      ]) {
        final p = parsePlugin('/p/demo', text);
        expect(p.broken, isTrue, reason: text);
        expect(p.problem, contains(why), reason: text);
        expect(p.tabs, isEmpty);
        expect(p.id, 'demo', reason: 'a broken plugin is still listed under its folder name');
      }
    });

    test('url without run needs a url; the listing keeps a broken plugin beside a good one', () {
      expect(parsePlugin('/p/demo', _manifest(tabs: [_tab(render: 'url', run: null)])).broken, isTrue);
      final out = '@@/p/a\n${_manifest(id: 'a')}\n@@/p/b\n{oops\n@@/p/c\n${_manifest(id: 'c')}\n';
      final ps = parsePluginListing(out);
      expect(ps.map((p) => (p.id, p.broken)), [('a', false), ('b', true), ('c', false)]);
      expect(parsePluginListing(''), isEmpty);
    });
  });

  group('secret', () {
    test('the manifest declares one secret; a non-object is broken; none is fine', () {
      String m(Object? secret) => jsonEncode({
            'id': 'demo',
            'name': 'Demo',
            if (secret != null) 'secret': secret,
            'tabs': [
              {'id': 't', 'title': 'T', 'on': ['rig'], 'render': 'markdown', 'run': 'x'},
            ],
          });
      final p = parsePlugin('/p/demo', m({'label': 'Demo token', 'help': 'Read-only'}));
      expect((p.secret?.label, p.secret?.help), ('Demo token', 'Read-only'));
      expect(p.withGit().secret?.label, 'Demo token');
      expect(parsePlugin('/p/demo', m(null)).secret, isNull);
      expect(parsePlugin('/p/demo', m('tok')).problem, contains('secret'));
    });

    test('the run command passes the secret file path, and only when declared', () {
      const tab = PluginTab(id: 't', title: 'T', on: {PluginScreen.rig}, render: PluginRender.markdown, run: 'x');
      final with_ = Plugin(id: 'demo', dir: '/p/demo', tabs: const [tab], secret: const PluginSecret('Demo token', ''));
      final env = {'PR_HOST': 'h'};
      expect(pluginRunCommand(with_, tab, env), contains('PR_SECRET_FILE='));
      expect(pluginRunCommand(with_, tab, env), contains('.config/pocketrig/secrets/demo'));
      expect(pluginRunCommand(Plugin(id: 'demo', dir: '/p/demo', tabs: const [tab]), tab, env), isNot(contains('PR_SECRET_FILE')));
      expect(() => pluginSecretPath('../x'), throwsArgumentError);
    });
  });

  group('page requests (act)', () {
    test('act is an html tab\'s command; elsewhere or not a command the plugin is broken', () {
      final ok = parsePlugin('/p/demo', _manifest(tabs: [_tab(render: 'html')..['act'] = 'node x.mjs act']));
      expect(ok.broken, isFalse, reason: ok.problem);
      expect(ok.tabs.single.act, 'node x.mjs act');
      expect(parsePlugin('/p/demo', _manifest(tabs: [_tab()])).tabs.single.act, isNull);
      expect(parsePlugin('/p/demo', _manifest(tabs: [_tab(render: 'markdown')..['act'] = 'x'])).problem, 'tab "main": act is only for html tabs');
      expect(parsePlugin('/p/demo', _manifest(tabs: [_tab(render: 'html')..['act'] = 3])).problem, 'tab "main": act is not a command');
      expect(pluginSummary(ok), contains('on request from its page: node x.mjs act'));
    });

    test('a page message is a request only with an id, a plain name and an object of args under the cap', () {
      final a = parsePluginAction('{"id":"r1","action":"comment","args":{"key":"k","body":"hi"}}')!;
      expect([a.id, a.name, jsonDecode(a.args)], ['r1', 'comment', {'key': 'k', 'body': 'hi'}]);
      expect(parsePluginAction('{"id":"r1","action":"doc"}')!.args, '{}');
      for (final bad in [
        'not json',
        '[]',
        '{"action":"doc"}',
        '{"id":"","action":"doc"}',
        '{"id":"r1","action":"Doc; rm -rf ~"}',
        '{"id":"r1","action":"doc","args":[1]}',
        '{"id":"r1","action":"doc","args":"x"}',
        jsonEncode({'id': 'r1', 'action': 'doc', 'args': {'b': 'x' * (pluginActionArgsCap + 1)}}),
        jsonEncode({'id': 'x' * 65, 'action': 'doc'}),
      ]) {
        expect(parsePluginAction(bad), isNull, reason: bad);
      }
    });

    test('the reply is a JavaScript call with the output as data', () {
      const evil = '</script>"); alert(1); ("';
      final js = pluginActionReply('r1', const PluginOutput(text: evil));
      expect(js, startsWith('window.pocketRigReply && window.pocketRigReply({'));
      expect(js, endsWith('});'));
      final arg = js.substring(js.indexOf('(', js.indexOf('&&')) + 1, js.length - 2);
      expect(jsonDecode(arg), {'id': 'r1', 'ok': true, 'text': evil});
      expect(jsonDecode(pluginActionReply('r2', const PluginOutput(error: 'No'))
          .replaceFirst('window.pocketRigReply && window.pocketRigReply(', '')
          .replaceFirst(RegExp(r'\);$'), '')), {'id': 'r2', 'ok': false, 'error': 'No'});
    });

    test('runs the tab\'s act, never its run, with PR_ACTION and PR_ARGS beside the screen\'s values', () async {
      final tmp = Directory.systemTemp.createTempSync('pr-act');
      addTearDown(() => tmp.deleteSync(recursive: true));
      const tab = PluginTab(
          id: 't', title: 'T', on: {PluginScreen.project}, render: PluginRender.html, run: 'echo RUN', act: r'printf "%s|%s|%s" "$PR_ACTION" "$PR_ARGS" "$PR_SCREEN"');
      final plugin = Plugin(id: 'demo', dir: tmp.path, tabs: const [tab]);
      final action = parsePluginAction(jsonEncode({'id': 'r', 'action': 'reply', 'args': {'body': "it's \$(touch pwned) `x`"}}))!;
      final out = await runPluginAction(
          SshExec.fake((c) async => (await Process.run('sh', ['-c', c])).stdout as String), plugin, tab, pluginEnv(host, PluginScreen.project), action);
      expect(out.ok, isTrue, reason: out.error);
      expect(out.text, 'reply|{"body":"it\'s \$(touch pwned) `x`"}|project');
      expect(File('${tmp.path}/pwned').existsSync(), isFalse);
      const noAct = PluginTab(id: 't', title: 'T', on: {PluginScreen.project}, render: PluginRender.html, run: 'echo RUN');
      final none = await runPluginAction(SshExec.fake((c) async => throw StateError('not run')), plugin, noAct, const {}, action);
      expect(none.error, 'This tab takes no actions.');
    });
  });

  group('running a tab', () {
    final tmp = Directory.systemTemp.createTempSync('pr-plugin');
    tearDownAll(() => tmp.deleteSync(recursive: true));
    final plugin = Plugin(id: 'demo', dir: tmp.path, tabs: const []);

    Future<PluginOutput> run(String cmd, Map<String, String> env) async {
      final tab = PluginTab(id: 't', title: 'T', on: const {PluginScreen.agent}, render: PluginRender.markdown, run: cmd);
      final r = await Process.run('sh', ['-c', pluginRunCommand(plugin, tab, env)]);
      return parsePluginOutput(r.stdout as String);
    }

    test('the environment has every PR_ variable, empty when unknown', () {
      final env = pluginEnv(host, PluginScreen.rig, rig: 'conveyor');
      expect(env.keys, ['PR_HOST', 'PR_SCREEN', 'PR_RIG', 'PR_PROJECT', 'PR_CWD', 'PR_SESSION', 'PR_TRANSCRIPT']);
      expect(env['PR_HOST'], 'mini');
      expect(env['PR_SCREEN'], 'rig');
      expect(env['PR_RIG'], 'conveyor');
      expect(env['PR_PROJECT'], '');
    });

    test('runs in the plugin folder and sees the values, however hostile they are', () async {
      const nasty = r'''it's $(touch pwned) `touch pwned` ; \ \n "q" & > x''';
      final env = pluginEnv(host, PluginScreen.agent, project: nasty, session: 'a b', cwd: '/w/ünï');
      final out = await run(r'pwd; printf "%s|%s|%s|%s" "$PR_PROJECT" "$PR_SESSION" "$PR_CWD" "$PR_SCREEN"', env);
      expect(out.ok, isTrue, reason: out.error);
      expect(out.text, '${tmp.path}\n$nasty|a b|/w/ünï|agent');
      expect(File('${tmp.path}/pwned').existsSync(), isFalse, reason: 'a value is data, never a command');
    });

    test('a project listed as ~/x reaches the plugin as the host\'s absolute path', () async {
      const tab = PluginTab(id: 't', title: 'T', on: {PluginScreen.project}, render: PluginRender.markdown, run: r'printf "%s|%s" "$PR_PROJECT" "$PR_SESSION"');
      final env = pluginEnv(host, PluginScreen.project, project: '~/my work', session: '~/not-a-path');
      final r = await Process.run('sh', ['-c', pluginRunCommand(plugin, tab, env)], environment: {'HOME': '/home/me'});
      expect(parsePluginOutput(r.stdout as String).text, '/home/me/my work|~/not-a-path');
    });

    test('finds a command in the usual install folders the SSH PATH lacks (node under nvm)', () async {
      final home = Directory('${tmp.path}/home')..createSync();
      final bin = Directory('${home.path}/.nvm/versions/node/v22.1.0/bin')..createSync(recursive: true);
      File('${bin.path}/nodeish').writeAsStringSync('#!/bin/sh\necho found\n');
      Process.runSync('chmod', ['+x', '${bin.path}/nodeish']);
      const tab = PluginTab(id: 't', title: 'T', on: {PluginScreen.agent}, render: PluginRender.markdown, run: 'nodeish');
      final r = await Process.run('/bin/sh', ['-c', pluginRunCommand(plugin, tab, {})],
          environment: {'HOME': home.path, 'PATH': '/usr/bin:/bin'}, includeParentEnvironment: false);
      final out = parsePluginOutput(r.stdout as String);
      expect(out.ok, isTrue, reason: out.error);
      expect(out.text.trim(), 'found');
    });

    test('PR_TRANSCRIPT is found on the host when the app does not know it, and never overwritten when it does', () async {
      const tab = PluginTab(id: 't', title: 'T', on: {PluginScreen.agent}, render: PluginRender.markdown, run: r'printf "%s" "$PR_TRANSCRIPT"');
      Future<String> go(String known) async {
        final env = pluginEnv(host, PluginScreen.agent, transcript: known);
        final r = await Process.run('sh', ['-c', pluginRunCommand(plugin, tab, env, locateTranscript: 'printf "%s\\n" /found/it.jsonl')]);
        return parsePluginOutput(r.stdout as String).text;
      }

      expect(await go(''), '/found/it.jsonl');
      expect(await go('/known.jsonl'), '/known.jsonl');
    });

    test('a failing command shows its stderr, a timeout or empty failure says so, success keeps stdout', () async {
      final bad = await run('echo partial; echo "boom: no caliber" >&2; exit 3', {});
      expect(bad.ok, isFalse);
      expect(bad.error, 'boom: no caliber');
      expect((await run('exit 5', {})).error, 'Exited with code 5.');
      expect((await run('exit 124', {})).error, contains('Timed out'));
      final empty = await run('true', {});
      expect(empty.ok, isTrue);
      expect(empty.text, '');
    });

    test('output is capped, and a binary or odd stream does not break the frame', () async {
      final big = await run('head -c 400000 /dev/zero | tr "\\0" a', {});
      expect(big.text.length, pluginOutputCap);
      final odd = await run('printf "a\\n\\n\\nb"', {});
      expect(odd.text, 'a\n\n\nb');
    });

    test('a command that sleeps is killed after the timeout, with what it started; a flood is cut at the cap and the writer stops', () async {
      Future<(PluginOutput, Duration)> go(String cmd, {int timeout = 20}) async {
        const base = PluginTab(id: 't', title: 'T', on: {PluginScreen.agent}, render: PluginRender.markdown);
        final tab = PluginTab(id: base.id, title: base.title, on: base.on, render: base.render, run: cmd);
        final t0 = DateTime.now();
        final r = await Process.run('sh', ['-c', pluginRunCommand(plugin, tab, {}, timeout: timeout)]);
        return (parsePluginOutput(r.stdout as String), DateTime.now().difference(t0));
      }

      final (slow, took) = await go('sleep 60', timeout: 1);
      expect(slow.error, contains('Timed out'));
      expect(took, lessThan(const Duration(seconds: 30)), reason: 'not 60 s: the script kills it itself, no timeout binary needed');

      // The child's own child (a node a script started) is killed with it, not left running.
      final pidFile = File('${tmp.path}/grandchild.pid');
      final (_, took2) = await go('sleep 300 & echo \$! > grandchild.pid; wait', timeout: 1);
      expect(took2, lessThan(const Duration(seconds: 30)));
      final pid = pidFile.readAsStringSync().trim();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect((await Process.run('kill', ['-0', pid])).exitCode, isNot(0), reason: 'the grandchild is gone');

      final (flood, took3) = await go('yes');
      expect(flood.ok, isTrue, reason: flood.error);
      expect(flood.text.length, pluginOutputCap);
      expect(took3, lessThan(const Duration(seconds: 15)), reason: 'yes never ends by itself: the full pipe stopped it');

      // A stderr flood is read and dropped (only its last lines are kept), never stored: it runs until the timeout.
      final (errFlood, took4) = await go('yes >&2', timeout: 1);
      expect(errFlood.error, contains('Timed out'));
      expect(took4, lessThan(const Duration(seconds: 30)));

      // A file bigger than 4 MB is the plugin's own business (no ulimit kills it).
      final (bigFile, _) = await go('head -c 6000000 /dev/zero > big.bin; echo done');
      expect(bigFile.ok, isTrue, reason: bigFile.error);
      expect(bigFile.text.trim(), 'done');
      expect(File('${tmp.path}/big.bin').lengthSync(), 6000000);
    });

    test('a background process the plugin leaves holding stdout does not hold the tab, under bash and under dash', () async {
      // dash has no job control without a terminal: the script must not depend on it.
      final shim = Directory('${tmp.path}/dashbin')..createSync();
      Link('${shim.path}/sh').createSync('/bin/dash');
      for (final (name, runner, env) in <(String, String, Map<String, String>)>[
        ('bash', '/bin/bash', {}),
        ('dash', '/bin/dash', {'PATH': '${shim.path}:${Platform.environment['PATH']}'}),
      ]) {
        const tab = PluginTab(id: 't', title: 'T', on: {PluginScreen.agent}, render: PluginRender.url);
        for (final (run, expected) in [('sleep 30 & echo http://x/', 'http://x/\n'), ('sleep 60', null)]) {
          final t = PluginTab(id: tab.id, title: tab.title, on: tab.on, render: tab.render, run: run);
          final t0 = DateTime.now();
          final r = await Process.run(runner, ['-c', pluginRunCommand(plugin, t, {}, timeout: 2)], environment: env);
          final out = parsePluginOutput(r.stdout as String);
          expect(DateTime.now().difference(t0), lessThan(const Duration(seconds: 10)), reason: '$name: $run');
          if (expected != null) {
            expect(out.ok, isTrue, reason: '$name: ${out.error}');
            expect(out.text, expected, reason: name);
          } else {
            expect(out.error, contains('Timed out'), reason: name);
          }
        }
      }
    });

    test('a host that cannot connect is an error in the tab, not an exception', () async {
      final saved = SshExec.debugConnect;
      addTearDown(() => SshExec.debugConnect = saved);
      SshExec.debugConnect = (_) async => throw StateError('no route');
      final ssh = SshExec.fake((_) async => throw StateError('no route'));
      const tab = PluginTab(id: 't', title: 'T', on: {PluginScreen.agent}, render: PluginRender.markdown, run: 'x');
      final out = await runPluginTab(ssh, plugin, tab, {});
      expect(out.ok, isFalse);
      expect(out.error, contains('no route'));
    });

    test('the unexpected answer of a host is an error', () {
      expect(parsePluginOutput('garbage').ok, isFalse);
      expect(parsePluginOutput('').ok, isFalse);
    });
  });

  group('renderers', () {
    PluginTab url({String? run, String? u}) =>
        PluginTab(id: 'p', title: 'P', on: const {PluginScreen.agent}, render: PluginRender.url, run: run, url: u);

    test('url: {address} is the host in the tab url and in what run printed; anything but http(s) is no page', () {
      expect(pluginPageUrl(url(u: 'http://{address}:19432/'), '', host).toString(), 'http://100.64.0.7:19432/');
      expect(pluginPageUrl(url(run: 'x'), 'http://{address}:19432/plan\nignored', host).toString(), 'http://100.64.0.7:19432/plan');
      expect(pluginPageUrl(url(run: 'x', u: 'http://{address}:1/'), '', host).toString(), 'http://100.64.0.7:1/',
          reason: 'run printed nothing: the tab\'s own url');
      expect(pluginPageUrl(url(run: 'x'), 'No plan review is open', host), isNull);
      expect(pluginPageUrl(url(run: 'x'), 'javascript:alert(1)', host), isNull);
      expect(pluginPageUrl(url(run: 'x'), 'file:///etc/passwd', host), isNull);
    });

    test('files: paths and links, the rest skipped; not a list is null', () {
      final files = parsePluginFiles(jsonEncode([
        {'path': '/w/plan.md'},
        {'path': 'relative.md'},
        {'url': 'https://claude.ai/artifact/abc', 'title': 'Report'},
        {'url': 'javascript:1'},
        {'title': 'nothing'},
        'x',
      ]))!;
      expect(files.map((f) => f.label), ['plan.md', 'Report']);
      expect(files.first.path, '/w/plan.md');
      expect(files.last.url.toString(), 'https://claude.ai/artifact/abc');
      expect(parsePluginFiles('{"a":1}'), isNull);
      expect(parsePluginFiles('nope'), isNull);
      expect(parsePluginFiles('[]'), isEmpty);
    });
  });

  group('tabs on a screen', () {
    Plugin two(String id) => parsePlugin('/p/$id', _manifest(id: id, tabs: [
          _tab(id: 'a', on: ['agent', 'rig']),
          _tab(id: 'b', on: ['rig']),
        ]));
    final h = Host(id: 'h', name: 'mini', address: 'x', sshUser: 'me');
    final plugins = [two('alpha'), two('beta'), parsePlugin('/p/bad', '{')];

    String keys(Host host, PluginScreen s) => pluginTabsFor(host, s, plugins).map((r) => r.key).join(' ');

    test('only the screen\'s tabs, in discovery order; broken plugins add none', () {
      expect(keys(h, PluginScreen.agent), 'alpha/a beta/a');
      expect(keys(h, PluginScreen.rig), 'alpha/a alpha/b beta/a beta/b');
      expect(keys(h, PluginScreen.host), '');
    });

    test('off hides a plugin\'s tabs; the saved order wins and the rest follow', () {
      h.pluginsOff = {'alpha'};
      expect(keys(h, PluginScreen.rig), 'beta/a beta/b');
      h.pluginsOff = {};
      h.pluginOrder = {'rig': ['beta/b', 'alpha/a', 'gone/x']};
      expect(keys(h, PluginScreen.rig), 'beta/b alpha/a alpha/b beta/a');
      expect(keys(h, PluginScreen.agent), 'alpha/a beta/a', reason: 'the order is per screen');
    });

    test('a host keeps on/off and order across a save', () {
      h.pluginsOff = {'beta'};
      h.pluginOrder = {'rig': ['beta/b', 'alpha/a']};
      final back = Host.fromJson(jsonDecode(jsonEncode(h.toJson())) as Map<String, Object?>);
      expect(back.pluginsOff, {'beta'});
      expect(back.pluginOrder, {'rig': ['beta/b', 'alpha/a']});
      expect(Host.fromJson({'id': 'x'}).pluginOrder, isEmpty, reason: 'an older record has none');
    });
  });

  group('discovery', () {
    test('lists a host once, keeps the answer, and refresh asks again', () async {
      final saved = SshExec.debugConnect;
      addTearDown(() => SshExec.debugConnect = saved);
      final asked = <String>[];
      SshExec.debugConnect = (_) async => SshExec.fake((c) async {
            asked.add(c);
            return '@@/p/demo\n${_manifest()}\n';
          });
      final store = PluginStore();
      expect(store.tabsFor(host, PluginScreen.agent), isEmpty, reason: 'not found yet');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(store.tabsFor(host, PluginScreen.agent).single.key, 'demo/main');
      expect(asked, hasLength(1));
      expect(asked.single, contains('plugin.json'));
      await store.refresh(host);
      expect(asked, hasLength(2));
    });

    test('an unreachable host is an error kept for settings, and asked again only on refresh', () async {
      final saved = SshExec.debugConnect;
      addTearDown(() => SshExec.debugConnect = saved);
      var n = 0;
      SshExec.debugConnect = (_) async {
        n++;
        throw StateError('no route');
      };
      final store = PluginStore();
      store.ensure(host);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(store.errorOf(host), contains('no route'));
      store.ensure(host);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(n, 1, reason: 'a screen being built is not a retry loop');
    });
  });
}
