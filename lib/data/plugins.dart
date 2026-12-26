import 'dart:async' show scheduleMicrotask;
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../models.dart';
import '../ssh/ssh_exec.dart';
import 'projects.dart' show shQuote, shellDir;

// A plugin is a folder on the host: ~/.config/pocketrig/plugins/<id>/plugin.json. The app runs the tab's `run` command there
// over SSH and renders what it prints. It never downloads or runs plugin code itself.

const pluginsDir = '~/.config/pocketrig/plugins';

/// Where a plugin's tab shows: the agent's panels (dock and phone sheet), a rig, a project, a host.
enum PluginScreen { agent, rig, project, host }

/// The screen's name as the app says it: a rig is a team, a host a computer.
String screenWord(PluginScreen s) => switch (s) { PluginScreen.rig => 'team', PluginScreen.host => 'computer', _ => s.name };

/// How a tab shows what `run` printed.
enum PluginRender { markdown, html, files, url }

/// `run`'s limits: a tab that hangs or floods fails, it never stalls the app.
const pluginTimeoutSeconds = 20;
const pluginOutputCap = 256 * 1024;

@immutable
class PluginTab {
  const PluginTab({required this.id, required this.title, required this.on, required this.render, this.run, this.url, this.act});
  final String id, title;
  final Set<PluginScreen> on;
  final PluginRender render;

  /// A shell command, run in the plugin's folder.
  final String? run;

  /// For [PluginRender.url]: the page, with `{address}` for the host's address. Without [run] this is the whole tab.
  final String? url;

  /// For [PluginRender.html]: a shell command the page can ask the app to run (see [PluginAction]), in the plugin's folder with
  /// the tab's environment plus `PR_ACTION` and `PR_ARGS`. What it prints goes back to the page. Null: the page cannot ask.
  final String? act;
}

/// Most bytes of `PR_ARGS` a page may send: a comment is at most 10 000 characters, and an environment value is not a file.
const pluginActionArgsCap = 32 * 1024;

/// A page's request to run its tab's [PluginTab.act]: `{"id": "…", "action": "<plain name>", "args": {…}}` posted to the
/// `PocketRig` channel. [args] is the JSON text of the object, passed on as `PR_ARGS`.
@immutable
class PluginAction {
  const PluginAction(this.id, this.name, this.args);
  final String id, name, args;
}

/// A page's message, or null when it is not a request the app runs: not JSON, no id, a name that is not plain, args that are
/// not an object or too long. The page is the plugin's own, but it is still checked: the name and args reach a shell.
PluginAction? parsePluginAction(String message) {
  if (message.length > pluginActionArgsCap + 1024) return null;
  Object? j;
  try {
    j = jsonDecode(message);
  } catch (_) {
    return null;
  }
  if (j is! Map) return null;
  final id = j['id'], name = j['action'], args = j['args'] ?? const {};
  if (id is! String || id.isEmpty || id.length > 64) return null;
  if (name is! String || !_idPattern.hasMatch(name)) return null;
  if (args is! Map) return null;
  final text = jsonEncode(args);
  if (utf8.encode(text).length > pluginActionArgsCap) return null;
  return PluginAction(id, name, text);
}

/// The JavaScript that hands [out] back to the page: `window.pocketRigReply({id, ok, text | error})`, when the page defines it.
/// jsonEncode's output is a JavaScript literal, so nothing in [out] runs.
String pluginActionReply(String id, PluginOutput out) {
  final reply = jsonEncode({'id': id, 'ok': out.ok, if (out.ok) 'text': out.text else 'error': out.error});
  return 'window.pocketRigReply && window.pocketRigReply($reply);';
}

/// A value the person types once in Settings (a token): the app writes it to a file on the host and the plugin reads it.
class PluginSecret {
  const PluginSecret(this.label, this.help);
  final String label, help;
}

/// Where a plugin's secret lives on its host. The id is re-checked: it is part of a path the app writes and deletes.
String pluginSecretPath(String id) {
  if (!_idPattern.hasMatch(id) || id.contains('..')) throw ArgumentError('Not a plugin id: $id');
  return '~/.config/pocketrig/secrets/$id';
}

class Plugin {
  Plugin({
    required this.id,
    required this.dir,
    this.name = '',
    this.description = '',
    this.version = '',
    this.tabs = const [],
    this.problem,
    this.git = false,
    this.secret,
  });
  final String id, dir, name, description, version;
  final List<PluginTab> tabs;

  /// One optional secret, entered in Settings > Plugins.
  final PluginSecret? secret;

  /// Installed from a git URL (its folder is a clone): Update fetches, asks, then fast-forwards.
  final bool git;

  /// Why the manifest is unusable: the plugin shows as broken in settings and adds no tabs.
  final String? problem;
  bool get broken => problem != null;
  String get title => name.isEmpty ? id : name;

  Plugin withGit() =>
      Plugin(id: id, dir: dir, name: name, description: description, version: version, tabs: tabs, problem: problem, git: true, secret: secret);
}

final _idPattern = RegExp(r'^[a-z0-9][a-z0-9._-]{0,63}$');

/// Reads one `plugin.json`. [folder] is the plugin's folder name, which must be its id. A bad manifest gives a broken plugin
/// that says why, never an exception: a plugin someone dropped on the host must not crash the app.
Plugin parsePlugin(String dir, String text, {bool checkFolder = true}) {
  final folder = dir.split('/').where((s) => s.isNotEmpty).lastOrNull ?? dir;
  Plugin broken(String why) => Plugin(id: folder, dir: dir, problem: why);
  Object? j;
  try {
    j = jsonDecode(text);
  } catch (_) {
    return broken('plugin.json is not valid JSON');
  }
  if (j is! Map) return broken('plugin.json is not an object');
  final id = j['id'];
  if (id is! String || !_idPattern.hasMatch(id)) return broken('id is missing or not a plain name');
  if (checkFolder && id != folder) return broken('id "$id" is not the folder name "$folder"');
  final name = j['name'];
  if (name is! String || name.trim().isEmpty) return broken('name is missing');
  final raw = j['tabs'];
  if (raw is! List || raw.isEmpty) return broken('tabs is missing or empty');
  final tabs = <PluginTab>[];
  for (final (i, t) in raw.indexed) {
    final at = 'tab ${i + 1}';
    if (t is! Map) return broken('$at is not an object');
    final tid = t['id'], title = t['title'];
    if (tid is! String || !_idPattern.hasMatch(tid)) return broken('$at: id is missing or not a plain name');
    if (tabs.any((x) => x.id == tid)) return broken('$at: id "$tid" is used twice');
    if (title is! String || title.trim().isEmpty) return broken('tab "$tid": title is missing');
    final on = <PluginScreen>{};
    final onRaw = t['on'];
    if (onRaw is! List || onRaw.isEmpty) return broken('tab "$tid": on is missing');
    for (final s in onRaw) {
      final screen = PluginScreen.values.where((v) => v.name == s).firstOrNull;
      if (screen == null) return broken('tab "$tid": unknown screen "$s"');
      on.add(screen);
    }
    final render = PluginRender.values.where((v) => v.name == t['render']).firstOrNull;
    if (render == null) return broken('tab "$tid": unknown render "${t['render']}"');
    final run = t['run'] is String && (t['run'] as String).trim().isNotEmpty ? t['run'] as String : null;
    final url = t['url'] is String && (t['url'] as String).trim().isNotEmpty ? t['url'] as String : null;
    if (run == null && !(render == PluginRender.url && url != null)) return broken('tab "$tid": run is missing');
    final act = t['act'] is String && (t['act'] as String).trim().isNotEmpty ? t['act'] as String : null;
    if (t['act'] != null && act == null) return broken('tab "$tid": act is not a command');
    if (act != null && render != PluginRender.html) return broken('tab "$tid": act is only for html tabs');
    tabs.add(PluginTab(id: tid, title: title.trim(), on: on, render: render, run: run, url: url, act: act));
  }
  String s(Object? v) => v is String ? v : '';
  PluginSecret? secret;
  final sj = j['secret'];
  if (sj is Map) {
    final label = s(sj['label']).trim();
    secret = PluginSecret(label.isEmpty ? 'Secret' : label, s(sj['help']).trim());
  } else if (sj != null) {
    return broken('secret is not an object');
  }
  return Plugin(
      id: id, dir: dir, name: name.trim(), description: s(j['description']), version: s(j['version']), tabs: tabs, secret: secret);
}

/// The listing [pluginListCommand] prints: `@@<folder>` then that folder's plugin.json, for each plugin.
List<Plugin> parsePluginListing(String out) {
  final plugins = <Plugin>[];
  String? dir;
  var git = false;
  final body = StringBuffer();
  void flush() {
    if (dir != null) {
      final p = parsePlugin(dir, body.toString());
      plugins.add(git ? p.withGit() : p);
    }
    body.clear();
    git = false;
  }

  for (final line in const LineSplitter().convert(out)) {
    if (line.startsWith('@@')) {
      flush();
      dir = line.substring(2).trim();
    } else if (dir != null && line == '##git') {
      git = true;
    } else if (dir != null) {
      body.writeln(line);
    }
  }
  flush();
  return plugins;
}

/// Prints every `plugins/*/plugin.json` on the host. A folder with no manifest is not a plugin and is skipped.
String pluginListCommand() => 'sh -c ${shQuote('''
for f in ${shellDir(pluginsDir)}/*/plugin.json; do
  [ -f "\$f" ] && { printf '@@%s\\n' "\${f%/plugin.json}"; [ -d "\${f%/plugin.json}/.git" ] && printf '##git\\n'; head -c 65536 "\$f"; printf '\\n'; }
done
true''')}';

/// What a tab's command is told: the screen it shows on and what that screen is about. Unknown values are empty.
Map<String, String> pluginEnv(
  Host host,
  PluginScreen screen, {
  String? rig,
  String? project,
  String? cwd,
  String? session,
  String? transcript,
}) =>
    {
      'PR_HOST': host.name,
      'PR_SCREEN': screen.name,
      'PR_RIG': rig ?? '',
      'PR_PROJECT': project ?? '',
      'PR_CWD': cwd ?? '',
      'PR_SESSION': session ?? '',
      'PR_TRANSCRIPT': transcript ?? '',
    };

/// The command that runs [tab] in [plugin]'s folder with [env], and prints its exit code, the tail of its stderr (base64, one
/// line), then its stdout. Every value is single-quoted: a project path or a session name from the host is data, never a
/// command. The script limits the plugin itself, with nothing the host must have beyond `sh`, `ps` and `awk`, and without shell
/// job control (dash has none without a terminal): a watchdog kills the command and everything it started (walking the process
/// tree with `ps`) after [timeout] seconds, exit code 124; stdout goes through a pipe read by `dd` (byte by byte, so what it has read is on disk
/// whenever it is stopped) that stops at the cap, and stderr through one read by `tail -c`, so a flood ends the writer or is dropped
/// instead of filling a file, and nothing limits how big a file the plugin may write. When the
/// command ends, the readers get a second to finish and are then closed: a background process the plugin left holding the pipe
/// does not hold the tab, and what it prints later is lost (so is its stderr, which `tail` writes only at the end). A long-lived server must detach itself (see plugins/README.md).
/// The app also gives up on its side.
///
/// [locateTranscript] is a shell snippet that prints the agent's log path (the chat's `locateLogScript`): it fills PR_TRANSCRIPT
/// on the host when the app does not know the path.
String pluginRunCommand(Plugin plugin, PluginTab tab, Map<String, String> env,
    {String? locateTranscript, int timeout = pluginTimeoutSeconds}) {
  // A folder the app lists as ~/x is a path on the host: expand it there, as the chat's other commands do (shellDir).
  const paths = {'PR_PROJECT', 'PR_CWD', 'PR_TRANSCRIPT'};
  final exports = [
    for (final e in env.entries) 'export ${e.key}=${paths.contains(e.key) ? shellDir(e.value) : shQuote(e.value)}',
    // The path only: the plugin reads the file itself.
    if (plugin.secret != null) 'export PR_SECRET_FILE=${shellDir(pluginSecretPath(plugin.id))}',
  ].join('; ');
  final run = shQuote(tab.run ?? 'true');
  return 'sh -c ${shQuote('''
# kt SIGNAL PID: the signal to PID's descendants, then PID.
kt() { for c in \$(ps -A -o pid= -o ppid= 2>/dev/null | awk -v p="\$2" '\$2==p{print \$1}'); do kt "\$1" "\$c"; done; kill -"\$1" "\$2" 2>/dev/null; }
d=\$(mktemp -d) || exit 1
mkfifo "\$d/f" "\$d/g" || exit 1
dd bs=1 count=$pluginOutputCap <"\$d/f" >"\$d/o" 2>/dev/null &
hd=\$!
tail -c 1500 <"\$d/g" >"\$d/e" &
td=\$!
(
  cd ${shQuote(plugin.dir)} || exit 127
  # SSH runs this without the login's .zshrc, where node (and rig with it) is usually put on PATH.
  # shortcut: the usual install folders, as host setup's find_node; widen when a plugin reports a missing command.
  for p in /opt/homebrew/bin /usr/local/bin "\$HOME"/.volta/bin "\$HOME"/.local/bin "\$HOME"/.local/node*/bin "\$HOME"/.nvm/versions/node/*/bin; do
    [ -d "\$p" ] && PATH="\$PATH:\$p"
  done
  export PATH
  $exports
  ${locateTranscript == null ? '' : '[ -n "\$PR_TRANSCRIPT" ] || export PR_TRANSCRIPT=\$( $locateTranscript )'}
  exec sh -c $run
) >"\$d/f" 2>"\$d/g" </dev/null &
pid=\$!
( sleep $timeout; : >"\$d/t"; kt TERM \$pid; sleep 1; kt KILL \$pid ) >/dev/null 2>&1 </dev/null &
wd=\$!
wait \$pid
c=\$?
kill \$wd >/dev/null 2>&1
i=0
while [ \$i -lt 10 ] && { kill -0 \$hd 2>/dev/null || kill -0 \$td 2>/dev/null; }; do sleep 0.1; i=\$((i+1)); done
kill \$hd \$td 2>/dev/null
wait \$hd \$td 2>/dev/null
[ -e "\$d/t" ] && c=124
# A writer stopped by the full pipe (SIGPIPE, or EPIPE where SIGPIPE is ignored) was not wrong: its output is cut at the cap.
[ \$c != 124 ] && [ "\$(wc -c <"\$d/o")" -ge $pluginOutputCap ] && c=0
echo \$c
base64 <"\$d/e" | tr -d '\\n'
echo
cat "\$d/o"
rm -rf "\$d"''')}';
}

/// Runs [action] with [tab]'s `act` over [ssh]: the tab's command frame (folder, PATH, limits, secret) with `PR_ACTION` and
/// `PR_ARGS` added to [env]. A tab with no `act` is an error, never its `run`.
Future<PluginOutput> runPluginAction(SshExec ssh, Plugin plugin, PluginTab tab, Map<String, String> env, PluginAction action) {
  final act = tab.act;
  if (act == null) return Future.value(const PluginOutput(error: 'This tab takes no actions.'));
  final asAct = PluginTab(id: tab.id, title: tab.title, on: tab.on, render: tab.render, run: act);
  return runPluginTab(ssh, plugin, asAct, {...env, 'PR_ACTION': action.name, 'PR_ARGS': action.args});
}

/// What a tab printed, or why it failed. [text] is stdout; [error] is set when the command failed (its stderr's last lines).
@immutable
class PluginOutput {
  const PluginOutput({this.text = '', this.error});
  final String text;
  final String? error;
  bool get ok => error == null;
}

PluginOutput parsePluginOutput(String raw) {
  final nl1 = raw.indexOf('\n');
  final nl2 = nl1 < 0 ? -1 : raw.indexOf('\n', nl1 + 1);
  final code = nl1 < 0 ? null : int.tryParse(raw.substring(0, nl1).trim());
  if (code == null || nl2 < 0) return const PluginOutput(error: 'The computer gave an unexpected answer.');
  var err = '';
  try {
    err = utf8.decode(base64.decode(raw.substring(nl1 + 1, nl2).trim()), allowMalformed: true).trim();
  } catch (_) {}
  if (code == 0) return PluginOutput(text: raw.substring(nl2 + 1));
  if (code == 124) return const PluginOutput(error: 'Timed out after $pluginTimeoutSeconds s.');
  return PluginOutput(error: err.isEmpty ? 'Exited with code $code.' : err);
}

/// Runs [tab] over [ssh]. A failed connection or a hang comes back as an error, not an exception.
Future<PluginOutput> runPluginTab(SshExec ssh, Plugin plugin, PluginTab tab, Map<String, String> env,
    {String? locateTranscript}) async {
  try {
    final raw = await ssh.run(pluginRunCommand(plugin, tab, env, locateTranscript: locateTranscript), timeout: const Duration(seconds: pluginTimeoutSeconds + 10));
    return parsePluginOutput(raw);
  } catch (e) {
    return PluginOutput(error: '$e');
  }
}

/// The page of a `url` tab: its own `url`, or the first line [text] printed, with `{address}` replaced by [host]'s address (in
/// either). Null when that is not an http(s) page: the tab then shows what the command printed instead of a dead page.
Uri? pluginPageUrl(PluginTab tab, String text, Host host) {
  final printed = text.trim().split('\n').first.trim();
  final raw = tab.run != null && printed.isNotEmpty ? printed : tab.url ?? '';
  final u = Uri.tryParse(raw.replaceAll('{address}', host.address));
  return u != null && (u.scheme == 'http' || u.scheme == 'https') && u.host.isNotEmpty ? u : null;
}

/// One card of a `files` tab: a file on the host, or a link.
@immutable
class PluginFile {
  const PluginFile({this.path, this.url, this.title});
  final String? path;
  final Uri? url;
  final String? title;
  String get label => title ?? (path ?? '$url').split('/').where((s) => s.isNotEmpty).lastOrNull ?? '$url';
}

/// `[{"path":"/abs/file","title"?}|{"url":"https://…","title"?}]`. Entries that are neither are skipped; null when it is not a list.
List<PluginFile>? parsePluginFiles(String text) {
  Object? j;
  try {
    j = jsonDecode(text);
  } catch (_) {
    return null;
  }
  if (j is! List) return null;
  final out = <PluginFile>[];
  for (final e in j) {
    if (e is! Map) continue;
    final title = e['title'] is String && (e['title'] as String).isNotEmpty ? e['title'] as String : null;
    final path = e['path'], url = e['url'] is String ? Uri.tryParse(e['url'] as String) : null;
    if (path is String && path.startsWith('/')) {
      out.add(PluginFile(path: path, title: title));
    } else if (url != null && (url.scheme == 'http' || url.scheme == 'https') && url.host.isNotEmpty) {
      out.add(PluginFile(url: url, title: title));
    }
  }
  return out;
}

/// A plugin's tab in a screen's list.
@immutable
class PluginTabRef {
  const PluginTabRef(this.plugin, this.tab);
  final Plugin plugin;
  final PluginTab tab;

  /// The key kept in a host's order list.
  String get key => '${plugin.id}/${tab.id}';
  String get title => tab.title;
}

/// [plugins]' tabs for [screen] on [host]: off plugins left out, the host's saved order first, the rest in discovery order.
List<PluginTabRef> pluginTabsFor(Host host, PluginScreen screen, List<Plugin> plugins) {
  final all = [
    for (final p in plugins)
      if (!p.broken && !host.pluginsOff.contains(p.id))
        for (final t in p.tabs)
          if (t.on.contains(screen)) PluginTabRef(p, t)
  ];
  final order = host.pluginOrder[screen.name] ?? const [];
  int rank(PluginTabRef r) {
    final i = order.indexOf(r.key);
    return i < 0 ? order.length : i;
  }

  // List.sort is not stable: the index keeps discovery order among tabs the saved order doesn't name.
  final indexed = all.indexed.toList()..sort((a, b) => rank(a.$2) != rank(b.$2) ? rank(a.$2) - rank(b.$2) : a.$1 - b.$1);
  return [for (final e in indexed) e.$2];
}

/// What each host has installed, found over SSH once per host and kept until a refresh. Screens read [tabsFor]; a host not
/// looked at yet is looked at the first time one asks, so a plugin costs one short command per host, not a poll.
class PluginStore extends ChangeNotifier {
  final _plugins = <String, List<Plugin>>{};
  final _loading = <String>{};
  final _errors = <String, String>{};

  /// [host]'s plugins, or empty until found.
  List<Plugin> pluginsOf(Host host) => _plugins[host.id] ?? const [];

  /// Why the last look at [host] failed, if it did.
  String? errorOf(Host host) => _errors[host.id];

  bool isLoading(Host host) => _loading.contains(host.id);

  /// True once [host] has been read: [pluginsOf] is then what it has, not just nothing yet.
  bool isKnown(Host host) => _plugins.containsKey(host.id);

  /// Looks at [host] when it has not been looked at.
  void ensure(Host host) {
    if (!_plugins.containsKey(host.id) && !_loading.contains(host.id) && !_errors.containsKey(host.id)) refresh(host);
  }

  List<PluginTabRef> tabsFor(Host host, PluginScreen screen) {
    ensure(host);
    return pluginTabsFor(host, screen, pluginsOf(host));
  }

  Future<void> refresh(Host host) async {
    if (!_loading.add(host.id)) return;
    scheduleMicrotask(notifyListeners);
    try {
      final out = await SshExec.use(host, (ssh) => ssh.run(pluginListCommand()));
      _plugins[host.id] = parsePluginListing(out);
      _errors.remove(host.id);
    } catch (e) {
      _errors[host.id] = '$e';
    } finally {
      _loading.remove(host.id);
      notifyListeners();
    }
  }

  /// Tells every screen showing plugin tabs that on/off or order changed.
  void changed() => notifyListeners();

  /// Shows [plugins] as found on [host], for tests.
  @visibleForTesting
  void seed(Host host, List<Plugin> plugins) {
    _plugins[host.id] = plugins;
    _errors.remove(host.id);
    notifyListeners();
  }

  /// Forgets what was found, for tests.
  @visibleForTesting
  void clear() {
    _plugins.clear();
    _errors.clear();
    _loading.clear();
  }
}

final pluginStore = PluginStore();

/// What a plugin will do, in words for the confirm: each tab with where it shows, how, and the command it runs on the host.
String pluginSummary(Plugin p) => [
      for (final t in p.tabs)
        '${t.title} · ${t.on.map(screenWord).join(', ')} · ${t.render.name}\n  ${t.run != null ? 'runs: ${t.run}' : 'opens: ${t.url}'}'
            '${t.act != null ? '\n  on request from its page: ${t.act}' : ''}',
    ].join('\n');
