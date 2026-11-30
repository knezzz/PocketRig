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

/// Settings › Plugins: for each host, the plugins on it (on or off, details, update, remove), a way to install one (the app's
/// catalog, a git URL; a folder dropped on the host shows up on refresh), and the order of their tabs on each screen.
class PluginsScreen extends StatelessWidget {
  const PluginsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final hosts = AppScope.of(context).hosts;
    return Scaffold(
      body: Column(children: [
        const PageHeader(title: 'Plugins'),
        Expanded(
          child: PageColumn(
            child: ListView(padding: const EdgeInsets.fromLTRB(20, 16, 20, 24), children: [
              Text('A plugin is a folder on the host with a plugin.json. Its tabs run the commands in it on the host, as you.',
                  style: TextStyle(fontSize: 12, color: Tokens.of(context).muted)),
              const SizedBox(height: 16),
              if (hosts.isEmpty) Text('Add a host first.', style: TextStyle(color: Tokens.of(context).muted)),
              for (final h in hosts) _HostPlugins(key: ValueKey(h.id), host: h),
            ]),
          ),
        ),
      ]),
    );
  }
}

String _screenLabel(PluginScreen s) => switch (s) {
      PluginScreen.agent => 'agent',
      PluginScreen.rig => 'rig',
      PluginScreen.project => 'project',
      PluginScreen.host => 'host',
    };

class _HostPlugins extends StatefulWidget {
  const _HostPlugins({super.key, required this.host});
  final Host host;

  @override
  State<_HostPlugins> createState() => _HostPluginsState();
}

class _HostPluginsState extends State<_HostPlugins> {
  Host get host => widget.host;
  bool _busy = false;
  List<CatalogPlugin>? _catalog;

  @override
  void initState() {
    super.initState();
    pluginStore.ensure(host);
    loadCatalog().then((c) {
      if (mounted) setState(() => _catalog = c);
    }, onError: (Object _) {});
  }

  /// Runs [op] with the busy mark, says how it went, and looks at the host again.
  Future<void> _do(Future<void> Function() op, String done) async {
    setState(() => _busy = true);
    try {
      await op();
      if (mounted) toast(context, done, kind: ToastKind.done);
    } catch (e) {
      if (mounted) toast(context, e is OpenRigException ? e.message : '$e', kind: ToastKind.problem);
    } finally {
      if (mounted) setState(() => _busy = false);
      await pluginStore.refresh(host);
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
    final canCatalog = _catalog?.any((c) => c.id == p.id) ?? false;
    final act = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(p.title, style: Theme.of(ctx).textTheme.titleMedium),
              Text(
                  [if (p.version.isNotEmpty) 'version ${p.version}', if (p.git) 'from git' else if (canCatalog) 'built in', p.dir].join(' · '),
                  style: mono(ctx, color: Tokens.of(ctx).muted)),
              if (p.description.isNotEmpty) ...[const SizedBox(height: 8), Text(p.description)],
              const SizedBox(height: 12),
              if (p.broken)
                Text('Unusable: ${p.problem}.', style: TextStyle(color: Tokens.of(ctx).removed))
              else
                SelectableText(pluginSummary(p), style: mono(ctx)),
              const SizedBox(height: 16),
              if (p.secret != null && !p.broken) ...[_SecretField(host: host, plugin: p), const SizedBox(height: 16)],
              if (p.git || canCatalog) ...[
                OutlinedButton(onPressed: () => Navigator.pop(ctx, 'update'), style: sheetAction, child: Text(p.git ? 'Check for update…' : 'Update from the app')),
                const SizedBox(height: 8),
              ],
              FilledButton(
                onPressed: () => Navigator.pop(ctx, 'remove'),
                style: FilledButton.styleFrom(backgroundColor: Tokens.of(ctx).kill, foregroundColor: Tokens.of(ctx).onAccent).merge(sheetAction),
                child: const Text('Remove…'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(onPressed: () => Navigator.pop(ctx), style: sheetAction, child: const Text('Close')),
            ]),
          ),
        ),
      ),
    );
    if (!mounted || act == null) return;
    if (act == 'update' && p.git) {
      await _updateFromGit(p);
    } else if (act == 'update') {
      await _do(() => installCatalogPlugin(host, _catalog!.firstWhere((c) => c.id == p.id), update: true), '${p.title} updated');
    } else if (act == 'remove') {
      final ok = await confirmSheet(context,
          title: 'Remove ${p.title}?', body: 'Deletes ${p.dir} on ${host.name}. Nothing else is touched.', action: 'Remove');
      if (ok && mounted) await _do(() => removePlugin(host, p), '${p.title} removed');
    }
  }

  /// Fetches, shows what the update would change and run, and applies it only when the person agrees.
  Future<void> _updateFromGit(Plugin p) async {
    setState(() => _busy = true);
    GitUpdate? update;
    try {
      update = await fetchGitUpdate(host, p);
      if (update == null && mounted) toast(context, '${p.title} is up to date', kind: ToastKind.info);
    } catch (e) {
      if (mounted) toast(context, e is OpenRigException ? e.message : '$e', kind: ToastKind.problem);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (update == null || !mounted) return;
    final ok = await confirmSheet(context,
        title: 'Update ${update.next.title}?',
        body: 'After the update its tabs run these commands on ${host.name}, as you:\n\n${pluginSummary(update.next)}\n\nChanged files:\n${update.stat}',
        action: 'Update',
        destructive: false);
    if (ok && mounted) await _do(() => applyGitUpdate(update!), '${p.title} updated');
  }

  Future<void> _installFromCatalog() async {
    final installed = {for (final p in pluginStore.pluginsOf(host)) p.id};
    final pick = await showModalBottomSheet<CatalogPlugin>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: Text('Built-in plugins', style: Theme.of(ctx).textTheme.titleMedium)),
            for (final c in _catalog ?? const <CatalogPlugin>[])
              OptionRow(
                title: Text(c.plugin.title),
                subtitle: Text(installed.contains(c.id) ? 'Already on ${host.name}' : c.plugin.description),
                onTap: installed.contains(c.id) ? null : () => Navigator.pop(ctx, c),
              ),
            if (_catalog == null || _catalog!.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Text('No built-in plugins in this build.')),
          ]),
        ),
      ),
    );
    if (pick != null && mounted) await _do(() => installCatalogPlugin(host, pick), '${pick.plugin.title} installed');
  }

  Future<void> _installFromGit() async {
    final url = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _GitUrlSheet(host: host),
    );
    if (url == null || !mounted) return;
    setState(() => _busy = true);
    GitCandidate? cand;
    try {
      cand = await cloneForReview(host, url);
    } catch (e) {
      if (mounted) toast(context, e is OpenRigException ? e.message : '$e', kind: ToastKind.problem);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (cand == null || !mounted) return;
    final ok = await confirmSheet(context,
        title: 'Install ${cand.plugin.title}?',
        body: 'Its tabs will run these commands on ${host.name}, as you:\n\n${pluginSummary(cand.plugin)}',
        action: 'Install',
        destructive: false);
    if (!ok || !mounted) {
      await discardCandidate(cand);
      return;
    }
    await _do(() => acceptCandidate(cand!), '${cand.plugin.title} installed');
  }

  void _reorder(PluginScreen screen, List<PluginTabRef> tabs, int from, int to) {
    final keys = [for (final t in tabs) t.key];
    keys.insert(to, keys.removeAt(from));
    setState(() => host.pluginOrder[screen.name] = keys);
    _save();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: pluginStore,
        builder: (context, _) {
          final k = Tokens.of(context);
          final plugins = pluginStore.pluginsOf(host);
          final error = pluginStore.errorOf(host);
          final loading = pluginStore.isLoading(host);
          return Padding(
            padding: const EdgeInsets.only(bottom: 22),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SectionLabel(host.name,
                  trailing: loading || _busy
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : IconButton(tooltip: 'Look again on ${host.name}', onPressed: () => pluginStore.refresh(host), icon: const Icon(Icons.refresh, size: 20))),
              if (error != null)
                ErrorBanner('Could not read plugins on ${host.name}: $error',
                    margin: const EdgeInsets.only(bottom: 8), action: 'Retry', onAction: () => pluginStore.refresh(host)),
              BorderedList(children: [
                for (final p in plugins)
                  RowTile(
                    minHeight: 56,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    onTap: () => _details(p),
                    trailing: p.broken ? null : Switch(value: !host.pluginsOff.contains(p.id), onChanged: (v) => _toggle(p, v)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text(p.title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                      Text(p.broken ? 'Unusable: ${p.problem}' : p.description.isEmpty ? '${p.tabs.length} tabs' : p.description,
                          maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: p.broken ? k.removed : k.muted)),
                    ]),
                  ),
                if (plugins.isEmpty && !loading && error == null)
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text('No plugins yet. Drop a folder into ~/.config/pocketrig/plugins/ on ${host.name}, or install one.',
                        style: TextStyle(fontSize: 13, color: k.muted)),
                  ),
                OptionRow(title: const Text('Install from the catalog'), trailing: const Icon(Icons.chevron_right, size: 20), onTap: _busy ? null : _installFromCatalog),
                OptionRow(title: const Text('Install from a git URL'), trailing: const Icon(Icons.chevron_right, size: 20), onTap: _busy ? null : _installFromGit),
              ]),
              for (final screen in PluginScreen.values)
                if (pluginTabsFor(host, screen, plugins) case final tabs when tabs.length > 1) ...[
                  SectionLabel('Tab order on the ${_screenLabel(screen)} screen'),
                  _OrderList(screen: screen, tabs: tabs, onReorder: (a, b) => _reorder(screen, tabs, a, b)),
                ],
            ]),
          );
        },
      );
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
                child: ListTile(
                  dense: true,
                  title: Text(t.title),
                  subtitle: Text(t.plugin.title),
                  trailing: ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle)),
                ),
              ),
          ],
        ),
      ]);
}

class _GitUrlSheet extends StatefulWidget {
  const _GitUrlSheet({required this.host});
  final Host host;

  @override
  State<_GitUrlSheet> createState() => _GitUrlSheetState();
}

class _GitUrlSheetState extends State<_GitUrlSheet> {
  final _url = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  void _go() {
    final p = gitUrlProblem(_url.text);
    if (p != null) {
      setState(() => _problem = p);
    } else {
      Navigator.pop(context, _url.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Install from a git URL', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Text('${widget.host.name} clones it, and you see what it would run before anything is installed. plugin.json must be at the repository root.',
              style: TextStyle(fontSize: 12, color: Tokens.of(context).muted)),
          const SizedBox(height: 12),
          TextField(
            controller: _url,
            autofocus: true,
            autocorrect: false,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(hintText: 'https://github.com/you/plugin.git', errorText: _problem),
            onSubmitted: (_) => _go(),
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: _go, style: sheetAction, child: const Text('Clone and review')),
        ]),
      );
}

/// The plugin's secret: typed here, written to the host, never shown again (only whether one is saved).
class _SecretField extends StatefulWidget {
  const _SecretField({required this.host, required this.plugin});
  final Host host;
  final Plugin plugin;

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
