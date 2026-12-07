import 'package:flutter/material.dart';

import '../api/openrig_client.dart' show OpenRigException;
import '../data/plugin_install.dart';
import '../data/plugins.dart';
import '../main.dart';
import '../models.dart';
import 'common.dart';
import 'kit.dart';
import 'page_column.dart';
import 'theme.dart';
import 'thinking_dots.dart';

/// Settings › Plugins, one host at a time: what is installed (on or off, and what it needs), what the app can still install,
/// and each plugin's own details. A folder dropped on the host shows up on refresh.
class PluginsScreen extends StatefulWidget {
  const PluginsScreen({super.key});

  @override
  State<PluginsScreen> createState() => _PluginsScreenState();
}

/// The width from which the screen is a window's, not a phone's.
const _wideFrom = 760.0;

/// Hosts with a plugin command running: outlives the page that started it.
final _busyHosts = ValueNotifier<Set<String>>(const {});

void _setBusy(Host host, bool busy) => _busyHosts.value = busy ? {..._busyHosts.value, host.id} : ({..._busyHosts.value}..remove(host.id));

/// "Project, agent and rig tab": where [p] shows, in the order its manifest names the screens.
String pluginWhere(Plugin p) {
  final s = {for (final t in p.tabs) ...t.on}.map((s) => s.name).toList();
  if (s.isEmpty) return '';
  final words = s.length == 1 ? s.first : '${s.sublist(0, s.length - 1).join(', ')} and ${s.last}';
  return '${words[0].toUpperCase()}${words.substring(1)} tab';
}

String _screenLabel(PluginScreen s) => switch (s) {
      PluginScreen.agent => 'agent',
      PluginScreen.rig => 'rig',
      PluginScreen.project => 'project',
      PluginScreen.host => 'host',
    };

class _PluginsScreenState extends State<PluginsScreen> {
  String? _hostId;
  late Host host;
  List<CatalogPlugin>? _catalog;

  /// Whether each plugin's secret is saved, by `host/plugin`; null while asking, or when the host could not say.
  final _secrets = <String, bool?>{};

  @override
  void initState() {
    super.initState();
    loadCatalog().then((c) {
      if (mounted) setState(() => _catalog = c);
    }, onError: (Object _) {});
  }

  String _key(Host h, Plugin p) => '${h.id}/${p.id}';

  /// Asks the host, once, about each secret it has not been asked about.
  void _lookForSecrets(Host h, List<Plugin> plugins) {
    for (final p in plugins) {
      final key = _key(h, p);
      if (p.broken || p.secret == null || _secrets.containsKey(key)) continue;
      _secrets[key] = null;
      hasPluginSecret(h, p).then((v) => mounted ? setState(() => _secrets[key] = v) : null, onError: (_) {});
    }
  }

  void _refresh() {
    _secrets.removeWhere((k, _) => k.startsWith('${host.id}/'));
    pluginStore.refresh(host);
  }

  CatalogPlugin? _inCatalog(String id) => _catalog?.where((c) => c.id == id).firstOrNull;

  /// The app carries a newer version than the host has. A git plugin would need a fetch to know, so it says nothing.
  bool _updatable(Plugin p) {
    final c = _inCatalog(p.id);
    if (p.git || p.broken || c == null) return false;
    final theirs = int.tryParse(p.version), ours = int.tryParse(c.plugin.version);
    return theirs != null && ours != null && ours > theirs;
  }

  /// Runs [op] on [h] with the busy mark, says how it went, and looks at the host again. [h] is passed in: the switcher may
  /// have moved on while a step before this one ran.
  Future<void> _do(Host h, Future<void> Function() op, String done) async {
    _setBusy(h, true);
    try {
      await op();
      if (mounted) toast(context, done, kind: ToastKind.done);
    } catch (e) {
      if (mounted) toast(context, e is OpenRigException ? e.message : '$e', kind: ToastKind.problem);
    } finally {
      _setBusy(h, false);
      await pluginStore.refresh(h);
    }
  }

  Future<void> _save() async {
    await AppScope.read(context).save();
    pluginStore.changed();
  }

  void _toggle(Plugin p, bool on) {
    setState(() => on ? host.pluginsOff.remove(p.id) : host.pluginsOff.add(p.id));
    _save();
  }

  Future<void> _details(Plugin p) async {
    final canCatalog = _inCatalog(p.id) != null;
    final act = await showDialogOrSheet<String>(
      context,
      child: Builder(
        builder: (ctx) {
          final k = Tokens.of(ctx);
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(p.title, style: Theme.of(ctx).textTheme.titleMedium),
                  Text(
                      [if (p.version.isNotEmpty) 'version ${p.version}', if (p.git) 'from git' else if (canCatalog) 'built in', p.dir].join(' · '),
                      style: mono(ctx, color: k.muted)),
                  if (p.description.isNotEmpty) ...[const SizedBox(height: 8), Text(p.description)],
                  const SizedBox(height: 12),
                  if (p.broken)
                    Text('Unusable: ${p.problem}.', style: TextStyle(color: k.removed))
                  else
                    SelectableText(pluginSummary(p), style: mono(ctx)),
                  const SizedBox(height: 16),
                  if (p.secret != null && !p.broken) ...[
                    _SecretField(host: host, plugin: p, onSaved: (v) => mounted ? setState(() => _secrets[_key(host, p)] = v) : null),
                    const SizedBox(height: 16),
                  ],
                  // The rows, then the one destructive row at the bottom (as every ⋯ list).
                  if (p.git || canCatalog)
                    OptionRow(
                      leading: const Icon(Icons.refresh, size: 20),
                      title: Text(p.git ? 'Check for update…' : 'Update from the app'),
                      onTap: () => Navigator.pop(ctx, 'update'),
                    ),
                  OptionRow(
                    leading: Icon(Icons.delete_outline, size: 20, color: k.kill),
                    title: Text('Delete plugin…', style: TextStyle(color: k.kill)),
                    onTap: () => Navigator.pop(ctx, 'delete'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(onPressed: () => Navigator.pop(ctx), style: sheetAction, child: const Text('Close')),
                ]),
              ),
            ),
          );
        },
      ),
    );
    if (!mounted || act == null) return;
    if (act == 'update' && p.git) {
      await _updateFromGit(p);
    } else if (act == 'update') {
      await _do(host, () => installCatalogPlugin(host, _inCatalog(p.id)!, update: true), '${p.title} updated');
    } else if (act == 'delete') {
      final ok = await confirmSheet(context,
          title: 'Delete ${p.title}?',
          body: 'Its files on ${host.name} are deleted: ${p.dir}. Nothing else is touched.',
          action: 'Delete plugin');
      if (ok && mounted) await _do(host, () => removePlugin(host, p), '${p.title} deleted');
    }
  }

  /// Fetches, shows what the update would change and run, and applies it only when the person agrees.
  Future<void> _updateFromGit(Plugin p) async {
    final h = host;
    _setBusy(h, true);
    GitUpdate? update;
    try {
      update = await fetchGitUpdate(h, p);
      if (update == null && mounted) toast(context, '${p.title} is up to date', kind: ToastKind.info);
    } catch (e) {
      if (mounted) toast(context, e is OpenRigException ? e.message : '$e', kind: ToastKind.problem);
    } finally {
      _setBusy(h, false);
    }
    if (update == null || !mounted) return;
    final ok = await confirmSheet(context,
        title: 'Update ${update.next.title}?',
        body: 'After the update its tabs run these commands on ${h.name}, as you:\n\n${pluginSummary(update.next)}\n\nChanged files:\n${update.stat}',
        action: 'Update',
        destructive: false);
    if (ok && mounted) await _do(h, () => applyGitUpdate(update!), '${p.title} updated');
  }

  Future<void> _installFromGit() async {
    final h = host;
    String? url, problem;
    do {
      url = await inputSheet(context,
          title: 'Install from a git URL',
          initial: url ?? '',
          hint: 'https://github.com/you/plugin.git',
          helper: problem ??
              '${h.name} clones it, and you see what it would run before anything is installed. plugin.json must be at the repository root.',
          action: 'Clone and review',
          code: true); // a URL: no autocorrect or suggestions
      if (url == null || !mounted) return;
      problem = gitUrlProblem(url);
    } while (problem != null);
    url = url.trim();
    _setBusy(h, true);
    GitCandidate? cand;
    try {
      cand = await cloneForReview(h, url);
    } catch (e) {
      if (mounted) toast(context, e is OpenRigException ? e.message : '$e', kind: ToastKind.problem);
    } finally {
      _setBusy(h, false);
    }
    if (cand == null || !mounted) return;
    final ok = await confirmSheet(context,
        title: 'Install ${cand.plugin.title}?',
        body: 'Its tabs will run these commands on ${h.name}, as you:\n\n${pluginSummary(cand.plugin)}',
        action: 'Install',
        destructive: false);
    if (!ok || !mounted) {
      await discardCandidate(cand);
      return;
    }
    await _do(h, () => acceptCandidate(cand!), '${cand.plugin.title} installed');
  }

  void _reorder(PluginScreen screen, List<PluginTabRef> tabs, int from, int to) {
    final keys = [for (final t in tabs) t.key];
    keys.insert(to, keys.removeAt(from));
    setState(() => host.pluginOrder[screen.name] = keys);
    _save();
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final hosts = store.hosts;
    if (hosts.isEmpty) {
      return Scaffold(
        body: Column(children: [
          const PageHeader(title: 'Plugins'),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Align(alignment: Alignment.topLeft, child: Text('Add a host first.', style: TextStyle(color: Tokens.of(context).muted))),
            ),
          ),
        ]),
      );
    }
    final wanted = _hostId ?? store.active?.id;
    host = hosts.firstWhere((h) => h.id == wanted, orElse: () => hosts.first);
    pluginStore.ensure(host);
    return Scaffold(
      body: LayoutBuilder(
        builder: (context, box) => ListenableBuilder(
          listenable: Listenable.merge([pluginStore, _busyHosts]),
          builder: (context, _) {
            final wide = box.maxWidth >= _wideFrom;
            final busy = _busyHosts.value.contains(host.id) || pluginStore.isLoading(host);
            _lookForSecrets(host, pluginStore.pluginsOf(host));
            final switcher = hosts.length < 2
                ? null
                : Segmented<String>(
                    values: [for (final h in hosts) h.id],
                    labels: [for (final h in hosts) h.name],
                    selected: host.id,
                    onChanged: (id) => setState(() => _hostId = id),
                    compact: wide,
                    semanticLabel: 'Host',
                  );
            // One slot for the dots and the button, so the header does not move.
            final refresh = SizedBox.square(
              dimension: 44,
              child: Center(
                child: busy
                    ? const ThinkingDots()
                    : IconButton(tooltip: 'Look again on ${host.name}', onPressed: _refresh, icon: const Icon(Icons.refresh, size: 20)),
              ),
            );
            final install = _busyHosts.value.contains(host.id) ? null : _installFromGit;
            return Column(children: [
              PageHeader(
                title: 'Plugins',
                beside: wide && switcher != null ? SingleChildScrollView(scrollDirection: Axis.horizontal, child: switcher) : null,
                actions: wide
                    ? [
                        OutlinedButton(onPressed: install, child: const Text('Install from git URL…')),
                        const SizedBox(width: 8),
                        refresh,
                      ]
                    : [refresh, IconButton(tooltip: 'Install from git URL', onPressed: install, icon: const Icon(Icons.add, size: 24))],
                bottom: !wide ? switcher : null,
              ),
              Expanded(child: pageBody(_list(context, wide))),
            ]);
          },
        ),
      ),
    );
  }

  Widget _list(BuildContext context, bool wide) {
    final k = Tokens.of(context);
    final muted = TextStyle(fontSize: 12, height: 1.5, color: k.muted);
    final plugins = pluginStore.pluginsOf(host);
    final error = pluginStore.errorOf(host);
    final known = pluginStore.isKnown(host);
    final installed = {for (final p in plugins) p.id};
    final open = [for (final c in _catalog ?? const <CatalogPlugin>[]) if (!installed.contains(c.id)) c];
    final busy = _busyHosts.value.contains(host.id);
    Widget label(String text) => Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 0), child: SectionLabel(text));
    Widget note(String text) => Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 8), child: Text(text, style: muted));
    return ListView(key: ValueKey(host.id), padding: const EdgeInsets.only(bottom: 24), children: [
      if (error != null)
        ErrorBanner('Could not read plugins on ${host.name}: $error',
            margin: const EdgeInsets.fromLTRB(20, 12, 20, 0), action: 'Retry', onAction: _refresh),
      label(known ? 'On ${host.name} · ${plugins.length}' : 'On ${host.name}'),
      if (known && plugins.isEmpty) note('No plugins yet.'),
      if (plugins.isNotEmpty) Divider(color: k.divider),
      for (final p in plugins) ...[_row(context, p, wide), Divider(color: k.divider)],
      // Only once the host has been read: before that, everything would look installable.
      if (known && _catalog != null) ...[
        label('Available in the app'),
        if (open.isEmpty)
          note(_catalog!.isEmpty ? 'No built-in plugins in this build.' : 'Every built-in plugin is on ${host.name}.')
        else ...[
          Divider(color: k.divider),
          for (final c in open) ...[
            RowTile(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              title: c.plugin.title,
              meta: [pluginWhere(c.plugin), if (c.plugin.description.isNotEmpty) c.plugin.description].join(' · '),
              trailing: PillButton('Install',
                  onPressed: busy ? null : () => _do(host, () => installCatalogPlugin(host, c), '${c.plugin.title} installed')),
            ),
            Divider(color: k.divider),
          ],
        ],
      ],
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
        child: Text.rich(
          TextSpan(children: [
            TextSpan(
                text: 'Plugins add tabs to the agent, project, rig and host screens. Each one runs on ${host.name}, as you. '
                    'You can also drop a plugin folder into '),
            TextSpan(text: '$pluginsDir/', style: mono(context, color: k.muted)),
            const TextSpan(text: ' there.'),
          ]),
          style: muted,
        ),
      ),
      for (final screen in PluginScreen.values)
        if (pluginTabsFor(host, screen, plugins) case final tabs when tabs.length > 1)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SectionLabel('Tab order on the ${_screenLabel(screen)} screen'),
              _OrderList(screen: screen, tabs: tabs, onReorder: (a, b) => _reorder(screen, tabs, a, b)),
            ]),
          ),
    ]);
  }

  /// An installed plugin: the row opens it, the switch only switches. Its one status label sits by the switch on a window,
  /// under the text on a phone.
  Widget _row(BuildContext context, Plugin p, bool wide) {
    final k = Tokens.of(context);
    final off = host.pluginsOff.contains(p.id);
    final (String, Color)? status = p.broken
        ? ('UNUSABLE', k.removed)
        : p.secret != null && _secrets[_key(host, p)] == false
            ? ('NEEDS TOKEN', k.amber)
            : _updatable(p)
                ? ('UPDATE', k.shell)
                : null;
    final badge = status == null
        ? null
        : Container(
            padding: wide ? const EdgeInsets.symmetric(horizontal: 6, vertical: 2) : EdgeInsets.zero,
            decoration: wide ? BoxDecoration(border: Border.all(color: status.$2)) : null,
            child: Text(status.$1, style: mono(context, size: 11, color: status.$2)),
          );
    return RowTile(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      onTap: () => _details(p),
      arrow: !wide,
      title: p.title,
      meta: p.broken ? p.problem : '${pluginWhere(p)}${off ? ' · off' : ''}',
      chips: wide || badge == null ? null : [badge],
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (wide && badge != null) ...[badge, const SizedBox(width: 10)],
        if (!p.broken) Switch(value: !off, onChanged: (v) => _toggle(p, v)),
      ]),
    );
  }
}

/// A screen's plugin tabs in the order they show, dragged by their handles. Built-in tabs always come first.
class _OrderList extends StatelessWidget {
  const _OrderList({required this.screen, required this.tabs, required this.onReorder});
  final PluginScreen screen;
  final List<PluginTabRef> tabs;
  final void Function(int from, int to) onReorder;

  @override
  Widget build(BuildContext context) => BorderedList(children: [
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          onReorderItem: onReorder,
          children: [
            for (final (i, t) in tabs.indexed)
              Material(
                key: ValueKey('${screen.name}|${t.key}'),
                color: Colors.transparent,
                child: RowTile(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  title: t.title,
                  meta: t.plugin.title,
                  trailing: ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle)),
                ),
              ),
          ],
        ),
      ]);
}

/// The plugin's secret: typed here, written to the host, never shown again (only whether one is saved).
class _SecretField extends StatefulWidget {
  const _SecretField({required this.host, required this.plugin, required this.onSaved});
  final Host host;
  final Plugin plugin;
  final ValueChanged<bool> onSaved;

  @override
  State<_SecretField> createState() => _SecretFieldState();
}

class _SecretFieldState extends State<_SecretField> {
  final _text = TextEditingController();
  bool? _saved;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    hasPluginSecret(widget.host, widget.plugin).then((v) => mounted ? setState(() => _saved = v) : null, onError: (_) {});
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() op, bool saved) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await op();
      widget.onSaved(saved);
      if (mounted) setState(() => _saved = saved);
      _text.clear();
    } catch (e) {
      if (mounted) setState(() => _error = e is OpenRigException ? e.message : 'Could not reach ${widget.host.name}.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final secret = widget.plugin.secret!;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(
        textField: true,
        label: secret.label,
        onTap: () {},
        child: TextField(
          controller: _text,
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: secret.label,
            helperText: secret.help.isEmpty ? null : secret.help,
            helperMaxLines: 3,
            hintText: _saved == true ? 'Saved. Type to replace.' : null,
          ),
        ),
      ),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(
          child: Text(_error ?? (_saved == true ? 'Saved on ${widget.host.name}' : _saved == false ? 'Not set' : ''),
              style: TextStyle(fontSize: 12, color: _error != null ? k.removed : k.muted)),
        ),
        if (_saved == true)
          TextButton(onPressed: _busy ? null : () => _run(() => clearPluginSecret(widget.host, widget.plugin), false), child: const Text('Clear')),
        FilledButton(
          onPressed: _busy || _text.text.trim().isEmpty ? null : () => _run(() => savePluginSecret(widget.host, widget.plugin, _text.text), true),
          child: const Text('Save'),
        ),
      ]),
    ]);
  }
}
