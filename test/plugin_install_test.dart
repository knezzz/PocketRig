import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/api/openrig_client.dart' show OpenRigException;
import 'package:pocket_rig/data/plugin_install.dart';
import 'package:pocket_rig/data/plugins.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ssh/ssh_exec.dart';

final host = Host(id: 'h', name: 'mini', address: 'x', sshUser: 'me');

const _manifest = '{"id":"demo","name":"Demo","tabs":[{"id":"t","title":"T","on":["rig"],"render":"markdown","run":"echo hi"}]}';

void main() {
  tearDown(() => SshExec.debugConnect = null);

  /// A fake host that records commands and answers by a rule per command.
  List<String> hostWith(String Function(String) answer) {
    final ran = <String>[];
    SshExec.debugConnect = (_) async => SshExec.fake((c) async {
          ran.add(c);
          return answer(c);
        });
    return ran;
  }

  group('catalog', () {
    test('the bundled plugins are the repo\'s plugins/ folders, each with a valid manifest and its files', () async {
      final catalog = await loadCatalog();
      expect(catalog.map((c) => c.id), ['artifacts', 'caliber', 'plannotator']);
      for (final c in catalog) {
        expect(c.plugin.broken, isFalse, reason: '${c.id}: ${c.plugin.problem}');
        expect(c.files.keys, contains('plugin.json'));
        expect(c.plugin.tabs, isNotEmpty);
      }
      expect(catalog.first.files.keys.any((f) => f.endsWith('.mjs')), isTrue, reason: 'the script is uploaded too');
    });

    test('install uploads the folder; an id already there is refused; update replaces it', () async {
      final c = (await loadCatalog()).first;
      var exists = false;
      final ran = hostWith((cmd) => cmd.contains('[ -e') ? (exists ? 'pocketrig-exists' : '') : '');
      await installCatalogPlugin(host, c);
      expect(ran.where((r) => r.contains('mkdir -p') && r.contains('plugins/${c.id}')), isNotEmpty);
      expect(ran.any((r) => r.contains('plugin.json.tmp') && r.contains('mv -f')), isTrue);
      expect(ran.any((r) => r.contains('plugins/${c.id}/${c.files.keys.last}')), isTrue);

      exists = true;
      ran.clear();
      await expectLater(installCatalogPlugin(host, c), throwsA(isA<OpenRigException>().having((e) => e.message, 'message', contains('Use Update'))));
      expect(ran.where((r) => r.contains('mv -f')), isEmpty, reason: 'nothing was written over it');
      await installCatalogPlugin(host, c, update: true);
      expect(ran.any((r) => r.contains('mv -f')), isTrue);
    });
  });

  group('git URL', () {
    test('only real git URLs, never an option or something with spaces', () {
      for (final ok in ['https://github.com/a/b.git', 'git@github.com:a/b.git', 'ssh://git@host/a/b', 'git://host/a/b', ' https://x.io/a/b ']) {
        expect(gitUrlProblem(ok), isNull, reason: ok);
      }
      for (final bad in ['', '--upload-pack=touch x', '-oProxyCommand=x', 'https://x.io/a b', 'ftp://x/y', 'file:///etc', 'just words']) {
        expect(gitUrlProblem(bad), isNotNull, reason: bad);
      }
    });

    test('clone aside, read the manifest, install only after accept; the url is quoted and after --', () async {
      final ran = hostWith((c) => c.contains('git clone') ? 'Cloning…\npocketrig-cloned\n' : c.contains('plugin.json') ? _manifest : 'pocketrig-moved');
      final cand = await cloneForReview(host, "https://x.io/a/it's.git");
      expect(cand.plugin.id, 'demo');
      expect(cand.plugin.tabs.single.run, 'echo hi', reason: 'what the confirm shows');
      final clone = ran.firstWhere((r) => r.contains('git clone'));
      expect(clone, contains('git clone --depth 1 --'));
      expect(clone, contains('GIT_TERMINAL_PROMPT=0'));
      expect(clone, contains('.incoming-'), reason: 'cloned aside, not into the plugins folder under its id');
      expect(ran.where((r) => r.contains('mv --')), isEmpty, reason: 'not installed before the person agrees');

      await acceptCandidate(cand);
      expect(ran.any((r) => r.contains('mv --') && r.contains('/plugins/demo')), isTrue);
    });

    test('declined: the clone is deleted; a failed clone and a repo without a manifest say why and leave nothing', () async {
      var ran = hostWith((c) => c.contains('git clone') ? 'pocketrig-cloned' : _manifest);
      final cand = await cloneForReview(host, 'https://x.io/a/b');
      await discardCandidate(cand);
      expect(ran.last, allOf(contains('rm -rf'), contains(cand.tmp)));

      ran = hostWith((c) => c.contains('git clone') ? "fatal: repository 'https://x.io/a/b/' not found\n" : '');
      await expectLater(cloneForReview(host, 'https://x.io/a/b'), throwsA(isA<OpenRigException>().having((e) => e.message, 'message', contains('not found'))));
      expect(ran.any((r) => r.contains('rm -rf')), isTrue);

      ran = hostWith((c) => c.contains('git clone') ? 'pocketrig-cloned' : '');
      await expectLater(cloneForReview(host, 'https://x.io/a/b'), throwsA(isA<OpenRigException>().having((e) => e.message, 'message', contains('no plugin.json'))));
      expect(ran.any((r) => r.contains('rm -rf')), isTrue);

      ran = hostWith((c) => c.contains('git clone') ? 'pocketrig-cloned' : '{"id":"BAD","name":"x","tabs":[]}');
      await expectLater(cloneForReview(host, 'https://x.io/a/b'), throwsA(isA<OpenRigException>()));
    });

    test('an id that is already installed is refused at accept and the clone removed', () async {
      final ran = hostWith((c) => c.contains('git clone') ? 'pocketrig-cloned' : c.contains('plugin.json') ? _manifest : (c.contains('[ -e') ? 'pocketrig-exists' : ''));
      final cand = await cloneForReview(host, 'https://x.io/a/b');
      await expectLater(acceptCandidate(cand), throwsA(isA<OpenRigException>()));
      expect(ran.last, contains('rm -rf'));
    });
  });

  group('update and remove', () {
    final p = Plugin(id: 'demo', dir: '/p/demo', git: true);

    test('a git plugin updates with a fast-forward pull; a failed pull says why', () async {
      var ran = hostWith((c) => 'Already up to date.\npocketrig-pulled');
      await updateGitPlugin(host, p);
      expect(ran.single, allOf(contains('git pull --ff-only'), contains('plugins/demo')));
      ran = hostWith((c) => 'fatal: Not possible to fast-forward, aborting.\n');
      await expectLater(updateGitPlugin(host, p), throwsA(isA<OpenRigException>().having((e) => e.message, 'message', contains('fast-forward'))));
    });

    test('remove deletes the plugin folder, and refuses an id that is not one plain name', () async {
      final ran = hostWith((_) => '');
      await removePlugin(host, p);
      expect(ran.single, allOf(startsWith('rm -rf --'), endsWith('/plugins/demo')));
      for (final bad in ['', '..', '../x', 'a/b', 'a b', '-rf', r'$(x)', '.hidden']) {
        await expectLater(removePlugin(host, Plugin(id: bad, dir: '/x')), throwsA(isA<OpenRigException>()), reason: bad);
      }
      expect(ran, hasLength(1), reason: 'no bad id reached the host');
    });
  });

  test('the listing marks a git plugin', () {
    final ps = parsePluginListing('@@/p/demo\n##git\n$_manifest\n@@/p/other\n$_manifest\n');
    expect([for (final p in ps) p.git], [true, false]);
  });
}
