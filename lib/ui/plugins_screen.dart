import 'package:flutter/material.dart';

import '../api/openrig_client.dart' show OpenRigException;
import '../data/host_store.dart' show isDesktop;
import '../data/plugin_install.dart';
import '../data/plugins.dart';
import '../main.dart';
import '../models.dart';
import 'common.dart';
import 'host_color.dart' show readableOn;
import 'kit.dart';
import 'page_column.dart';
import 'theme.dart';
import 'thinking_dots.dart';

/// Settings › Plugins, one host at a time: what is installed (on or off, and what it needs), what the app can still install,
/// and each plugin's own details. A folder dropped on the host shows up on refresh.
class PluginsScreen extends StatefulWidget {
  /// [forHost]: this computer's plugins only (no computer switcher); [embedded]: a tab of its page, with a slim action row for a header.
  const PluginsScreen({super.key, this.forHost, this.embedded = false});
  final Host? forHost;
  final bool embedded;

  @override
  State<PluginsScreen> createState() => _PluginsScreenState();
}

/// The width from which the screen is a window's, not a phone's.
const _wideFrom = 880.0;

/// Hosts with a plugin command running: outlives the page that started it.
final _busyHosts = ValueNotifier<Set<String>>(const {});

void _setBusy(Host host, bool busy) => _busyHosts.value = busy ? {..._busyHosts.value, host.id} : ({..._busyHosts.value}..remove(host.id));

/// "Project, agent and team tab": where [p] shows, in the order its manifest names the screens.
String pluginWhere(Plugin p) {
  final s = {for (final t in p.tabs) ...t.on}.map(screenWord).toList();
  if (s.isEmpty) return '';
  final words = s.length == 1 ? s.first : '${s.sublist(0, s.length - 1).join(', ')} and ${s.last}';
  return '${words[0].toUpperCase()}${words.substring(1)} tab';
}

/// Runs [op] on [h] with the busy mark, says how it went, and looks at the host again. True when it worked. The messenger is
/// taken first, so a failure is still said after the page that started it has gone.
Future<bool> _do(BuildContext context, Host h, Future<void> Function() op, String done) async {
  final messenger = ScaffoldMessenger.of(context);
  final k = Tokens.of(context);
  _setBusy(h, true);
  var ok = false;
  try {
    await op();
    ok = true;
    toastOn(messenger, k, done, kind: ToastKind.done);
  } catch (e) {
    toastOn(messenger, k, e is OpenRigException ? e.message : '$e', kind: ToastKind.problem);
  } finally {
    _setBusy(h, false);
    await pluginStore.refresh(h);
  }
  return ok;
}

Future<void> _toggle(BuildContext context, Host h, Plugin p, bool on) async {
  on ? h.pluginsOff.remove(p.id) : h.pluginsOff.add(p.id);
  final store = AppScope.read(context);
  pluginStore.changed();
  await store.save();
}

class _PluginsScreenState extends State<PluginsScreen> {
  String? _hostId;

  /// The plugin in the right pane of a wide window.
  String? _pluginId;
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

  void _secretSaved(String key, bool saved) {
    if (mounted) setState(() => _secrets[key] = saved);
  }

  CatalogPlugin? _inCatalog(String id) => _catalog?.where((c) => c.id == id).firstOrNull;

  /// The app carries a newer version than the host has. A git plugin would need a fetch to know, so it says nothing.
  bool _updatable(Plugin p) {
    final c = _inCatalog(p.id);
    if (p.git || p.broken || c == null) return false;
    final theirs = int.tryParse(p.version), ours = int.tryParse(c.plugin.version);
    return theirs != null && ours != null && ours > theirs;
  }

  /// The plugin's page: pushed on a phone. A wide window has it beside the list.
  Widget _page(Host h, Plugin p, {required bool wide}) => _PluginPage(
        key: ValueKey('${h.id}/${p.id}'),
        host: h,
        plugin: p,
        builtIn: _inCatalog(p.id),
        wide: wide,
        onSecret: (v) => _secretSaved(_key(h, p), v),
      );

  void _open(Plugin p, bool wide) {
    if (wide) {
      setState(() => _pluginId = p.id);
      return;
    }
    final h = host;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        body: ListenableBuilder(
          listenable: Listenable.merge([pluginStore, _busyHosts]),
          builder: (context, _) {
            // The host's current word on it: an update changes it, a delete takes it away.
            final now = pluginStore.pluginsOf(h).where((x) => x.id == p.id).firstOrNull;
            return now == null ? const Column(children: [PageHeader(title: 'Plugins')]) : _page(h, now, wide: false);
          },
        ),
      ),
    ));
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
    await _do(context, h, () => acceptCandidate(cand!), '${cand.plugin.title} installed');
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
              child: Align(alignment: Alignment.topLeft, child: Text('Add a computer first.', style: TextStyle(color: Tokens.of(context).muted))),
            ),
          ),
        ]),
      );
    }
    final wanted = widget.forHost?.id ?? _hostId ?? store.active?.id;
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
            final switcher = hosts.length < 2 || widget.forHost != null
                ? null
                : FilterPills<String>(
                    values: [for (final h in hosts) h.id],
                    labels: [for (final h in hosts) h.name],
                    selected: host.id,
                    onChanged: (id) => setState(() => _hostId = id),
                    semanticLabel: 'Computer',
                  );
            // One slot for the dots and the button, so the header does not move.
            final refresh = SizedBox.square(
              dimension: 48,
              child: Center(
                child: busy
                    ? const ThinkingDots()
                    : IconButton(tooltip: 'Look again on ${host.name}', onPressed: _refresh, icon: const Icon(Icons.refresh, size: 20)),
              ),
            );
            final install = _busyHosts.value.contains(host.id) ? null : _installFromGit;
            return Column(children: [
              if (widget.embedded)
                Padding(
                  padding: pagePadding(top: 8, bottom: 0),
                  child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                    OutlinedButton(onPressed: install, child: const Text('Install from git URL…')),
                    const SizedBox(width: 8),
                    refresh,
                  ]),
                )
              else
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
              Expanded(child: wide ? _masterDetail(context) : pageBody(_list(context, false))),
            ]);
          },
        ),
      ),
    );
  }

  Widget _masterDetail(BuildContext context) {
    final plugins = pluginStore.pluginsOf(host);
    final shown = plugins.where((p) => p.id == _pluginId).firstOrNull ?? plugins.firstOrNull;
    // Nothing to show on the right: the list alone, not a rule with an empty half.
    if (shown == null) return _list(context, true);
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        width: 420,
        decoration: BoxDecoration(border: Border(right: BorderSide(color: Tokens.of(context).border))),
        child: _list(context, true, selected: shown.id),
      ),
      Expanded(child: _page(host, shown, wide: true)),
    ]);
  }

  Widget _list(BuildContext context, bool wide, {String? selected}) {
    final k = Tokens.of(context);
    final muted = TextStyle(fontSize: kSmall, height: 1.5, color: k.muted);
    final plugins = pluginStore.pluginsOf(host);
    final error = pluginStore.errorOf(host);
    final known = pluginStore.isKnown(host);
    final installed = {for (final p in plugins) p.id};
    final open = [for (final c in _catalog ?? const <CatalogPlugin>[]) if (!installed.contains(c.id)) c];
    final busy = _busyHosts.value.contains(host.id);
    final side = _asCards ? pageMargin : 20.0; // the Mac's page margin
    Widget label(String text) => Padding(padding: EdgeInsets.fromLTRB(side, 12, side, 0), child: SectionLabel(text));
    Widget note(String text) => Padding(padding: EdgeInsets.fromLTRB(side, 4, side, 8), child: Text(text, style: muted));
    return ListView(key: ValueKey(host.id), padding: const EdgeInsets.only(bottom: 24), children: [
      if (error != null)
        ErrorBanner('Could not read plugins on ${host.name}: $error',
            margin: EdgeInsets.fromLTRB(side, 12, side, 0), action: 'Retry', onAction: _refresh),
      label(known ? 'On ${host.name} · ${plugins.length}' : 'On ${host.name}'),
      if (known && plugins.isEmpty) note('No plugins yet.'),
      if (plugins.isNotEmpty && !_asCards) Divider(color: k.divider),
      if (_asCards)
        _cardGrid(context, [for (final p in plugins) _row(context, p, wide, selected: p.id == selected)])
      else
        for (final p in plugins) ...[_row(context, p, wide, selected: p.id == selected), Divider(color: k.divider)],
      // Only once the host has been read: before that, everything would look installable.
      if (known && _catalog != null) ...[
        label('Available in the app'),
        if (open.isEmpty)
          note(_catalog!.isEmpty ? 'No built-in plugins in this build.' : 'Every built-in plugin is on ${host.name}.')
        else ...[
          if (!_asCards) Divider(color: k.divider),
          if (_asCards)
            _cardGrid(context, [for (final c in open) _availableRow(context, c, busy)])
          else
            for (final c in open) ...[_availableRow(context, c, busy), Divider(color: k.divider)],
        ],
      ],
      Padding(
        padding: EdgeInsets.fromLTRB(side, 16, side, 0),
        child: Text.rich(
          TextSpan(children: [
            TextSpan(
                text: 'Plugins add tabs to the agent, project, team and computer screens. Each one runs on ${host.name}, as you. '
                    'You can also drop a plugin folder into '),
            TextSpan(text: '$pluginsDir/', style: mono(context, color: k.muted)),
            const TextSpan(text: ' there.'),
          ]),
          style: muted,
        ),
      ),
    ]);
  }

  Widget _availableRow(BuildContext context, CatalogPlugin c, bool busy) => RowTile(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              trailing: OutlinedButton(
                  style: compactAction,
                  onPressed: busy ? null : () => _do(context, host, () => installCatalogPlugin(host, c), '${c.plugin.title} installed'),
                  child: const Text('Install')),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(c.plugin.title, style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w500, height: 1.3)),
                const SizedBox(height: 2),
                Text([pluginWhere(c.plugin), if (c.plugin.description.isNotEmpty) c.plugin.description].join(' · '),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
              ]),
            );

  /// On a Mac window the Computer tab lists plugins as cards in a grid (at least 320 wide each) instead of rows in a list.
  bool get _asCards => widget.embedded && isDesktop;

  Widget _cardGrid(BuildContext context, List<Widget> items) {
    final k = Tokens.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(pageMargin, 12, pageMargin, 4),
      child: LayoutBuilder(builder: (context, box) {
        final cols = (box.maxWidth + pageGap) ~/ (320 + pageGap);
        final n = cols < 1 ? 1 : cols;
        final cell = (box.maxWidth - pageGap * (n - 1)) / n;
        return Wrap(spacing: pageGap, runSpacing: pageGap, children: [
          for (final w in items)
            SizedBox(
                width: cell,
                child: DecoratedBox(
                    decoration: BoxDecoration(color: k.surface, border: Border.all(color: k.border), borderRadius: BorderRadius.circular(kCardRadius)),
                    child: w)),
        ]);
      }),
    );
  }

  /// An installed plugin: the row opens it, the switch only switches. Its one status label sits by the switch on a window,
  /// under the text on a phone.
  Widget _row(BuildContext context, Plugin p, bool wide, {required bool selected}) {
    final k = Tokens.of(context);
    final off = host.pluginsOff.contains(p.id);
    final (String, Color)? status = p.broken
        ? ('Unusable', readableOn(k.removed, selected ? k.surface : k.ground))
        : p.secret != null && _secrets[_key(host, p)] == false
            ? ('Needs token', k.accent)
            : _updatable(p)
                ? ('Update', k.added)
                : null;
    final badge = status == null
        ? null
        : Container(
            padding: wide ? const EdgeInsets.symmetric(horizontal: 6, vertical: 2) : EdgeInsets.zero,
            decoration: wide ? BoxDecoration(border: Border.all(color: status.$2), borderRadius: BorderRadius.circular(kRadius)) : null,
            child: Text(status.$1, style: metaText(context, color: status.$2)),
          );
    final row = RowTile(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      onTap: () => _open(p, wide),
      arrow: !wide,
      title: p.title,
      meta: p.broken ? p.problem : '${pluginWhere(p)}${off ? ' · off' : ''}',
      chips: wide || badge == null ? null : [badge],
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (wide && badge != null) ...[badge, if (!p.broken) const SizedBox(width: 10)],
        if (!p.broken) Switch(value: !off, onChanged: (v) => _toggle(context, host, p, v)),
      ]),
    );
    if (!selected) return row;
    // The fill is on a Material, so the row's ripple still shows over it.
    return Semantics(
      selected: true,
      child: Material(
        color: k.surface,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(border: Border(left: BorderSide(color: k.accent, width: 2))),
          child: row,
        ),
      ),
    );
  }
}

/// One plugin: what it is, its token, where it shows, what it runs on the host, and Update and Delete at the bottom. [wide]
/// is the right pane of a window; otherwise a page of its own, with the switch in its header.
class _PluginPage extends StatelessWidget {
  const _PluginPage({super.key, required this.host, required this.plugin, required this.builtIn, required this.wide, required this.onSecret});
  final Host host;
  final Plugin plugin;

  /// The app's own copy of this plugin, when it has one.
  final CatalogPlugin? builtIn;
  final bool wide;
  final ValueChanged<bool> onSecret;

  Future<void> _update(BuildContext context) async {
    final h = host, p = plugin;
    if (!p.git) {
      await _do(context, h, () => installCatalogPlugin(h, builtIn!, update: true), '${p.title} updated');
      return;
    }
    // Fetches, shows what the update would change and run, and applies it only when the person agrees.
    _setBusy(h, true);
    GitUpdate? update;
    try {
      update = await fetchGitUpdate(h, p);
      if (update == null && context.mounted) toast(context, '${p.title} is up to date', kind: ToastKind.info);
    } catch (e) {
      if (context.mounted) toast(context, e is OpenRigException ? e.message : '$e', kind: ToastKind.problem);
    } finally {
      _setBusy(h, false);
    }
    if (update == null || !context.mounted) return;
    final ok = await confirmSheet(context,
        title: 'Update ${update.next.title}?',
        body: 'After the update its tabs run these commands on ${h.name}, as you:\n\n${pluginSummary(update.next)}\n\nChanged files:\n${update.stat}',
        action: 'Update',
        destructive: false);
    if (ok && context.mounted) await _do(context, h, () => applyGitUpdate(update!), '${p.title} updated');
  }

  Future<void> _delete(BuildContext context) async {
    final h = host, p = plugin;
    // Taken before the plugin, and this page's body with it, can leave.
    final route = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    final ok = await confirmSheet(context,
        title: 'Delete ${p.title}?',
        body: 'Its files on ${h.name} are deleted: ${p.dir}. Nothing else is touched.',
        action: 'Delete plugin');
    if (!ok || !context.mounted) return;
    final deleted = await _do(context, h, () => removePlugin(h, p), '${p.title} deleted');
    if (deleted && !wide && route != null && route.isCurrent) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final p = plugin;
    final busy = _busyHosts.value.contains(host.id);
    final on = !host.pluginsOff.contains(p.id);
    final toggle = p.broken ? null : Switch(value: on, onChanged: (v) => _toggle(context, host, p, v));
    final from = [
      if (p.version.isNotEmpty) 'v${p.version}',
      p.git ? 'from git' : builtIn != null ? 'built into the app' : 'added by hand',
      wide ? p.dir : 'on ${host.name}',
    ].join(' · ');
    final update = p.git || builtIn != null ? (p.git ? 'Check for update…' : 'Update from the app') : null;
    final side = wide ? 32.0 : 20.0;

    final body = ListView(padding: EdgeInsets.fromLTRB(side, wide ? 24 : 16, side, 24), children: [
      if (wide) ...[
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
              child: Semantics(
                  header: true,
                  child: Text(p.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.headlineSmall))),
          const SizedBox(width: 16),
          if (busy) const Padding(padding: EdgeInsets.only(right: 12, top: 8), child: ThinkingDots()),
          if (toggle != null) ...[
            Padding(padding: const EdgeInsets.only(top: 8), child: Text(on ? 'On' : 'Off', style: TextStyle(color: k.muted))),
            const SizedBox(width: 10),
            toggle,
          ],
        ]),
        const SizedBox(height: 6),
      ],
      Text(from, style: mono(context, color: k.muted)),
      if (p.description.isNotEmpty) ...[
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: Text(p.description)),
        ),
      ],
      if (p.broken) ...[
        const SizedBox(height: 16),
        Text('Unusable', style: metaText(context, color: readableOn(k.removed, k.ground))),
        const SizedBox(height: 4),
        Text('${p.problem}.', style: TextStyle(color: readableOn(k.removed, k.ground))),
      ] else ...[
        if (p.secret != null) ...[const SizedBox(height: 20), _SecretBox(host: host, plugin: p, wide: wide, onSaved: onSecret)],
        const SizedBox(height: 20),
        const SectionLabel('Where it shows'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final screen in {for (final t in p.tabs) ...t.on})
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(border: Border.all(color: k.border), borderRadius: BorderRadius.circular(kRadius)),
              child: Text(_place(screen), style: TextStyle(fontSize: kText)),
            ),
        ]),
        // Only where there is something to order: more than one plugin tab on a screen this one is on.
        if (!host.pluginsOff.contains(p.id) &&
            p.tabs.expand((t) => t.on).any((screen) => pluginTabsFor(host, screen, pluginStore.pluginsOf(host)).length > 1)) ...[
          const SizedBox(height: 8),
          Text(
              // By the device, as the tab bar itself: a narrow Mac window shows the phone's page, and still drags with the mouse.
              isDesktop
                  ? "To change the order, drag the tab in the screen's tab bar (on a computer's page, its row)."
                  : "To move a tab, long-press it in the screen's tab bar and drag (on a computer's page, its row).",
              style: TextStyle(fontSize: kSmall, color: k.muted)),
        ],
        const SizedBox(height: 20),
        SectionLabel('What it runs on ${host.name}'),
        BorderedList(children: [
          for (final t in p.tabs) ...[
            _runs(
                context,
                t.run != null
                    ? (p.tabs.length > 1 ? 'Opening ${t.title}' : 'Opening the tab')
                    : (p.tabs.length > 1 ? '${t.title} opens' : 'Opens'),
                t.run ?? t.url!),
            if (t.act != null) _runs(context, 'When its page asks', t.act!),
          ],
        ]),
      ],
    ]);

    final actions = wide
        ? Container(
            padding: EdgeInsets.symmetric(horizontal: side, vertical: 16),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: k.border))),
            child: Row(children: [
              if (update != null) OutlinedButton(onPressed: busy ? null : () => _update(context), child: Text(update)),
              const Spacer(),
              OutlinedButton(
                onPressed: busy ? null : () => _delete(context),
                style: OutlinedButton.styleFrom(foregroundColor: k.kill),
                child: const Text('Delete plugin…'),
              ),
            ]),
          )
        : DecoratedBox(
            decoration: BoxDecoration(border: Border(top: BorderSide(color: k.border))),
            child: SafeArea(
              top: false,
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (update != null) ...[
                  _footRow(update, null, busy ? null : () => _update(context)),
                  Divider(color: k.divider),
                ],
                _footRow('Delete plugin…', k.kill, busy ? null : () => _delete(context)),
              ]),
            ),
          );

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (!wide)
        PageHeader(title: p.title, actions: [
          if (busy) const Padding(padding: EdgeInsets.only(right: 12), child: ThinkingDots()),
          if (toggle != null) toggle,
        ]),
      Expanded(child: wide ? body : pageBody(body)),
      actions,
    ]);
  }

  /// A phone's action row, on the page's 20 gutter; dimmed while the host is busy.
  Widget _footRow(String label, Color? color, VoidCallback? onTap) => Opacity(
        opacity: onTap == null ? .38 : 1,
        child: RowTile(
          minHeight: 48,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          onTap: onTap,
          child: Text(label, style: TextStyle(fontSize: kText, color: color)),
        ),
      );

  /// "Project · tab 2 of 3": the screen, and on a window where this plugin's tab sits among the host's plugin tabs there.
  String _place(PluginScreen screen) {
    final name = '${screenWord(screen)[0].toUpperCase()}${screenWord(screen).substring(1)}';
    if (!wide) return name;
    final tabs = pluginTabsFor(host, screen, pluginStore.pluginsOf(host));
    final mine = [for (final (i, t) in tabs.indexed) if (t.plugin.id == plugin.id) i + 1];
    return mine.isEmpty || tabs.length < 2 ? name : '$name · tab ${mine.join(', ')} of ${tabs.length}';
  }

  /// One command: what sets it off, and the command itself (selectable), side by side on a window.
  Widget _runs(BuildContext context, String when, String command) {
    final label = Text(when, style: TextStyle(fontSize: kText));
    final code = SelectableText(command, textAlign: wide ? TextAlign.right : TextAlign.left, style: mono(context, color: Tokens.of(context).muted));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: wide
          ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [label, const SizedBox(width: 16), Expanded(child: code)])
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [label, const SizedBox(height: 2), code]),
    );
  }
}

/// The plugin's secret: typed here, written to the host, never shown again (only whether one is saved). Outlined in the accent
/// colour until one is.
class _SecretBox extends StatefulWidget {
  const _SecretBox({required this.host, required this.plugin, required this.wide, required this.onSaved});
  final Host host;
  final Plugin plugin;
  final bool wide;
  final ValueChanged<bool> onSaved;

  @override
  State<_SecretBox> createState() => _SecretBoxState();
}

class _SecretBoxState extends State<_SecretBox> {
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
    final wide = widget.wide;
    final field = Semantics(
      textField: true,
      label: secret.label,
      onTap: () {},
      child: TextField(
        controller: _text,
        obscureText: true,
        enableSuggestions: false,
        autocorrect: false,
        style: mono(context),
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(hintText: _saved == true ? 'Saved. Type to replace.' : 'Paste it here'),
      ),
    );
    final save = FilledButton(
      onPressed: _busy || _text.text.trim().isEmpty ? null : () => _run(() => savePluginSecret(widget.host, widget.plugin, _text.text), true),
      child: const Text('Save'),
    );
    final help = Text(
      [if (secret.help.isNotEmpty) secret.help, if (wide) 'Saved on ${widget.host.name}, never shown again.'].join(' '),
      style: TextStyle(fontSize: kSmall, color: k.muted),
    );
    final clear = _saved != true
        ? null
        : TextButton(onPressed: _busy ? null : () => _run(() => clearPluginSecret(widget.host, widget.plugin), false), child: const Text('Clear'));
    final status = switch (_saved) {
      false => wide ? "Not set · the tab can't load yet" : 'Not set',
      true => 'Saved',
      null => '',
    };
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: k.surface, border: Border.all(color: _saved == false ? k.accent : k.border), borderRadius: BorderRadius.circular(kCardRadius)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // Label left, state right; the state drops under the label when they don't fit on one line.
        Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, runSpacing: 4, children: [
          Text(secret.label, style: const TextStyle(fontWeight: FontWeight.w500)),
          Text(status, style: metaText(context, color: _saved == false ? k.accent : k.muted)),
        ]),
        const SizedBox(height: 10),
        if (wide) Row(children: [Expanded(child: field), const SizedBox(width: 8), save]) else field,
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: help),
          if (clear != null) clear,
          if (!wide) ...[const SizedBox(width: 8), save],
        ]),
        if (_error != null) ...[const SizedBox(height: 4), Text(_error!, style: TextStyle(fontSize: kSmall, color: readableOn(k.removed, k.surface)))],
      ]),
    );
  }
}
