import 'dart:math';

import 'package:flutter/services.dart' show AssetBundle, AssetManifest, rootBundle;

import '../api/openrig_client.dart' show OpenRigException;
import '../models.dart';
import '../ssh/ssh_exec.dart';
import 'host_setup.dart' show uploadCommands;
import 'plugins.dart';
import 'projects.dart' show shQuote;

// Installing is copying a folder onto the host: from the app's bundled catalog, from a git URL (cloned aside, shown, then moved
// in only after the person confirms), or by dropping it there. Nothing here runs a plugin.

const _base = r'"$HOME"/.config/pocketrig/plugins';

/// A first-party plugin bundled with the app (the repo's `plugins/<id>/`): its parsed manifest and its files, to upload.
class CatalogPlugin {
  const CatalogPlugin(this.plugin, this.files);
  final Plugin plugin;

  /// File name → text. Plugin folders are flat.
  final Map<String, String> files;
  String get id => plugin.id;
}

/// The bundled plugins, by id. A folder whose manifest is broken is left out: it could not be installed.
Future<List<CatalogPlugin>> loadCatalog({AssetBundle? bundle}) async {
  final b = bundle ?? rootBundle;
  final assets = (await AssetManifest.loadFromAssetBundle(b)).listAssets().where((a) => a.startsWith('plugins/')).toList();
  final out = <CatalogPlugin>[];
  final ids = {for (final a in assets) if (a.split('/').length == 3) a.split('/')[1]}.toList()..sort();
  for (final id in ids) {
    final files = {
      for (final a in assets)
        if (a.startsWith('plugins/$id/') && a.split('/').length == 3) a.split('/')[2]: await b.loadString(a),
    };
    final plugin = parsePlugin('plugins/$id', files['plugin.json'] ?? '');
    if (!plugin.broken) out.add(CatalogPlugin(plugin, files));
  }
  return out;
}

/// Copies [c] to [host]. [update] replaces a plugin that is there; without it an existing id is refused (nothing is
/// overwritten that the person did not ask to update). shortcut: files a newer version dropped stay on the host.
Future<void> installCatalogPlugin(Host host, CatalogPlugin c, {bool update = false}) => SshExec.use(host, (ssh) async {
      final dir = '$_base/${c.id}';
      if (!update && (await ssh.run('[ -e $dir ] && echo pocketrig-exists; true')).contains('pocketrig-exists')) {
        throw OpenRigException('${c.plugin.title} is already on ${host.name}. Use Update.');
      }
      for (final e in c.files.entries) {
        for (final cmd in uploadCommands(e.key, e.value, dir: dir)) {
          await ssh.run(cmd);
        }
      }
    });

/// Null when [url] can be cloned: a https, http, ssh or git URL, or `user@host:path`. Never something git would read as an option.
String? gitUrlProblem(String url) {
  final u = url.trim();
  if (u.isEmpty) return 'Paste a git URL.';
  if (u.startsWith('-') || RegExp(r'\s').hasMatch(u)) return 'That is not a git URL.';
  if (RegExp(r'^(https?|ssh|git)://[^/\s]+/\S+$').hasMatch(u) || RegExp(r'^[\w.-]+@[\w.-]+:\S+$').hasMatch(u)) return null;
  return 'Use an https://, ssh:// or git@host:path URL.';
}

/// A plugin cloned aside on the host for the person to look at before it is installed. Not installed yet: nothing in the
/// plugins folder, nothing run.
class GitCandidate {
  const GitCandidate(this.host, this.tmp, this.plugin);
  final Host host;

  /// The clone's folder on the host (inside the plugins folder, under a name that is never a plugin id).
  final String tmp;
  final Plugin plugin;
}

String _incoming() => '.incoming-${Random().nextInt(1 << 32).toRadixString(36)}';

/// Clones [url] (depth 1) beside the installed plugins and reads its manifest. Throws with git's own words when the clone
/// fails, or when the repository has no usable `plugin.json` at its root; the clone is removed in both cases.
Future<GitCandidate> cloneForReview(Host host, String url) async {
  final problem = gitUrlProblem(url);
  if (problem != null) throw OpenRigException(problem);
  final name = _incoming();
  final dir = '$_base/$name';
  return SshExec.use(host, (ssh) async {
    Future<String> login(String script) =>
        ssh.runLogin('sh -c ${shQuote(script)}').timeout(const Duration(seconds: 120));
    final cloned = await login('mkdir -p $_base && GIT_TERMINAL_PROMPT=0 git clone --depth 1 -- ${shQuote(url.trim())} $dir 2>&1 '
        '&& echo pocketrig-cloned');
    if (!cloned.contains('pocketrig-cloned')) {
      await ssh.run('rm -rf -- $dir');
      final why = cloned.trim().split('\n').where((l) => l.trim().isNotEmpty).lastOrNull;
      throw OpenRigException(why == null ? 'git could not clone that URL.' : 'git: $why');
    }
    final text = await ssh.run('head -c 65536 $dir/plugin.json 2>/dev/null; true');
    final plugin = parsePlugin(dir, text, checkFolder: false);
    if (plugin.broken) {
      await ssh.run('rm -rf -- $dir');
      throw OpenRigException(text.trim().isEmpty ? 'That repository has no plugin.json at its root.' : 'plugin.json: ${plugin.problem}.');
    }
    return GitCandidate(host, name, plugin);
  });
}

/// Moves a reviewed clone into place under its id. Refused when the id is already installed (the clone is removed).
Future<void> acceptCandidate(GitCandidate c) => SshExec.use(c.host, (ssh) async {
      final from = '$_base/${c.tmp}', to = '$_base/${c.plugin.id}';
      final out = await ssh.run('if [ -e $to ]; then rm -rf -- $from; echo pocketrig-exists; else mv -- $from $to && echo pocketrig-moved; fi');
      if (out.contains('pocketrig-exists')) throw OpenRigException('${c.plugin.title} is already on ${c.host.name}.');
      if (!out.contains('pocketrig-moved')) throw OpenRigException('Could not move the plugin into place.');
    });

/// Drops a reviewed clone the person declined.
Future<void> discardCandidate(GitCandidate c) =>
    SshExec.use(c.host, (ssh) => ssh.run('rm -rf -- $_base/${c.tmp}')).then((_) {}, onError: (_) {});

/// `git pull` in a git-installed plugin's folder.
Future<String> updateGitPlugin(Host host, Plugin p) => SshExec.use(host, (ssh) async {
      _checkId(p.id);
      final out = await ssh
          .runLogin('sh -c ${shQuote('cd $_base/${p.id} && GIT_TERMINAL_PROMPT=0 git pull --ff-only 2>&1 && echo pocketrig-pulled')}')
          .timeout(const Duration(seconds: 120));
      if (!out.contains('pocketrig-pulled')) {
        throw OpenRigException('git: ${out.trim().split('\n').where((l) => l.trim().isNotEmpty).lastOrNull ?? 'pull failed'}');
      }
      return out;
    });

/// Deletes [p]'s folder on [host]. The id is checked to be one plain name first: it is part of a `rm -rf`.
Future<void> removePlugin(Host host, Plugin p) => SshExec.use(host, (ssh) async {
      _checkId(p.id);
      await ssh.run('rm -rf -- $_base/${p.id}');
    });

void _checkId(String id) {
  if (!RegExp(r'^[a-z0-9][a-z0-9._-]{0,63}$').hasMatch(id) || id.contains('..')) throw OpenRigException('Not a plugin id: $id');
}
