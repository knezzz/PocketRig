import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../chat/session_log.dart' show locateLogScript;
import '../data/fleet.dart' show fleet;
import '../data/host_store.dart' show isDesktop;
import '../data/plugins.dart';
import '../main.dart' show AppScope;
import '../models.dart';
import '../ssh/ssh_exec.dart';
import 'agent_panels.dart' show PanelEmpty, PanelPreviewHost;
import 'artifact_viewer.dart';
import 'common.dart';
import 'kit.dart';
import 'open_link.dart';
import 'theme.dart';
import 'web_backdrop.dart';

/// Two addresses are one origin when scheme, host and port match.
bool sameOrigin(Uri a, Uri b) => a.scheme == b.scheme && a.host == b.host && a.port == b.port;

/// What a plugin's page may do: [PluginTab.render] `html` never navigates; `url` navigates within [page]'s origin and hands
/// every other link to the browser.
enum PluginNav { allow, browser, block }

PluginNav pluginNavigation(Uri? page, String request, {required bool stayOnOrigin}) {
  final to = Uri.tryParse(request);
  if (to == null) return PluginNav.block;
  if (request.startsWith('about:')) return PluginNav.allow;
  if (!stayOnOrigin) return to.scheme == 'http' || to.scheme == 'https' ? PluginNav.browser : PluginNav.block;
  if (page != null && sameOrigin(page, to)) return PluginNav.allow;
  return to.scheme == 'http' || to.scheme == 'https' ? PluginNav.browser : PluginNav.block;
}

/// A plugin's page: [html] shown as it is, or [url] loaded. Tests replace [pluginWebBuilder]: a web view needs a platform.
@immutable
class PluginWeb {
  const PluginWeb({this.html, this.url, this.onAction});
  final String? html;
  final Uri? url;

  /// Set for an html tab with an `act` command: the page's `PocketRig.postMessage` requests run through it (see [PluginAction]).
  final Future<PluginOutput> Function(PluginAction action)? onAction;
}

/// Requests a page may have running at once; more are answered "busy" at once, so a page in a loop cannot queue SSH commands.
const pluginActionsInFlight = 4;

/// Runs one page request with [run] and returns the JavaScript that answers it. [inFlight] counts the requests still running.
@visibleForTesting
Future<String?> answerPluginMessage(String message, Future<PluginOutput> Function(PluginAction) run, ValueNotifier<int> inFlight) async {
  final action = parsePluginAction(message);
  if (action == null) {
    // A request the app does not run still gets an answer when it has an id, so the page never waits forever.
    final id = _idOf(message);
    return id == null ? null : pluginActionReply(id, const PluginOutput(error: 'The app did not understand the request.'));
  }
  if (inFlight.value >= pluginActionsInFlight) return pluginActionReply(action.id, const PluginOutput(error: 'Busy, try again.'));
  inFlight.value++;
  try {
    PluginOutput out;
    try {
      out = await run(action);
    } catch (e) {
      out = PluginOutput(error: '$e');
    }
    return pluginActionReply(action.id, out);
  } finally {
    inFlight.value--;
  }
}

String? _idOf(String message) {
  try {
    final j = jsonDecode(message);
    final id = j is Map ? j['id'] : null;
    return id is String && id.isNotEmpty && id.length <= 64 ? id : null;
  } catch (_) {
    return null;
  }
}

Widget Function(BuildContext, PluginWeb) pluginWebBuilder = (context, web) => _PluginWebView(web);

class _PluginWebView extends StatefulWidget {
  const _PluginWebView(this.web);
  final PluginWeb web;

  @override
  State<_PluginWebView> createState() => _PluginWebViewState();
}

class _PluginWebViewState extends State<_PluginWebView> {
  WebViewController? _c;
  final _inFlight = ValueNotifier(0);

  @override
  void dispose() {
    _inFlight.dispose();
    super.dispose();
  }

  Future<void> _onMessage(String message) async {
    final run = widget.web.onAction;
    if (run == null) return;
    final js = await answerPluginMessage(message, run, _inFlight);
    if (js != null && mounted) await _c?.runJavaScript(js).catchError((Object _) {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c != null) return;
    final k = Tokens.of(context);
    final page = widget.web.url;
    final c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (r) {
          if (!r.isMainFrame) return NavigationDecision.navigate;
          switch (pluginNavigation(page, r.url, stayOnOrigin: page != null)) {
            case PluginNav.allow:
              return NavigationDecision.navigate;
            case PluginNav.browser:
              launchUrl(Uri.parse(r.url), mode: LaunchMode.externalApplication).catchError((Object _) => false);
              return NavigationDecision.prevent;
            case PluginNav.block:
              return NavigationDecision.prevent;
          }
        },
        onPageFinished: (_) {
          if (k.isDark && widget.web.html != null) {
            _c?.runJavaScript(groundIfUnstyled(k.ground)).catchError((Object _) {});
          }
        },
      ));
    if (widget.web.onAction != null) c.addJavaScriptChannel('PocketRig', onMessageReceived: (m) => _onMessage(m.message));
    if (page != null) {
      c.loadRequest(page);
    } else {
      c.loadHtmlString(k.isDark ? withDarkScheme(widget.web.html ?? '') : widget.web.html ?? '');
    }
    setWebBackdrop(c, k.ground);
    _c = c;
  }

  @override
  Widget build(BuildContext context) => _c == null ? const SizedBox.shrink() : WebViewWidget(controller: _c!);
}

/// What a plugin tab shows: runs the tab's command on [host] and renders what it printed with the tab's `render`. A failed
/// command shows its stderr and a Retry; nothing printed says "Nothing here yet". Opens a file in the dock's main area or, with
/// [onOpenFile], where the caller says (the phone's sheet closes itself first).
class PluginTabView extends StatefulWidget {
  const PluginTabView({super.key, required this.host, required this.item, required this.env, this.locateTranscript, this.onOpenFile});
  final Host host;
  final PluginTabRef item;
  final Map<String, String> env;

  /// A host-side snippet that prints the agent's log path, for PR_TRANSCRIPT when [env] has none.
  final String? locateTranscript;
  final void Function(BuildContext context, String path)? onOpenFile;

  @override
  State<PluginTabView> createState() => _PluginTabViewState();
}

class _PluginTabViewState extends State<PluginTabView> {
  /// What each tab printed last time, so a tab you come back to shows it at once while it runs again under it.
  static final _last = <String, PluginOutput>{};

  Future<PluginOutput>? _run;
  PluginOutput? _out;

  /// The shown output came from the cache and the command is running again.
  bool _stale = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(PluginTabView old) {
    super.didUpdateWidget(old);
    if (old.item.key != widget.item.key || old.host.id != widget.host.id || !mapEquals(old.env, widget.env)) _load();
  }

  void _load() {
    final tab = widget.item.tab;
    final id = '${widget.host.id}|${widget.item.key}|${widget.env}';
    _out = _last[id];
    _stale = _out != null;
    // A url tab with no command is the page itself: nothing to run.
    final run = tab.run == null
        ? Future.value(const PluginOutput())
        : SshExec.use(widget.host, (ssh) => runPluginTab(ssh, widget.item.plugin, tab, widget.env, locateTranscript: widget.locateTranscript))
            .catchError((Object e) => PluginOutput(error: '$e'));
    _run = run;
    run.then((o) {
      _last[id] = o;
      if (mounted && _run == run) {
        setState(() {
          _out = o;
          _stale = false;
        });
      }
    });
  }

  Future<void> _refresh() async {
    setState(_load);
    await _run;
  }

  /// A request from the page: the tab's `act` on the same host with the same environment.
  Future<PluginOutput> _act(PluginAction action) =>
      SshExec.use(widget.host, (ssh) => runPluginAction(ssh, widget.item.plugin, widget.item.tab, widget.env, action))
          .catchError((Object e) => PluginOutput(error: '$e'));

  void _open(String path) => widget.onOpenFile != null
      ? widget.onOpenFile!(context, path)
      : PanelPreviewHost.open(context, (_) => ArtifactViewer(path: path));

  @override
  Widget build(BuildContext context) {
    final out = _out;
    if (out == null) return const Center(child: CircularProgressIndicator());
    final shown = !out.ok
        ? ListView(children: [
            ErrorBanner(out.error!, action: 'Retry', onAction: () => setState(_load)),
          ])
        : _render(context, out.text);
    // Cached output is not the current answer: a thin bar says it is being asked again.
    return !_stale
        ? shown
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const LinearProgressIndicator(minHeight: 2),
            Expanded(child: shown),
          ]);
  }

  Widget _render(BuildContext context, String text) {
    final tab = widget.item.tab;
    switch (tab.render) {
      case PluginRender.url:
        final page = pluginPageUrl(tab, text, widget.host);
        if (page != null) return KeyedSubtree(key: ValueKey(page), child: pluginWebBuilder(context, PluginWeb(url: page)));
        return _empty(text);
      case PluginRender.html:
        return text.trim().isEmpty
            ? _empty(text)
            // Keyed by what it shows: a refresh that printed something else loads it; the same text leaves the page as it is.
            : KeyedSubtree(key: ValueKey(text), child: pluginWebBuilder(context, PluginWeb(html: text, onAction: tab.act == null ? null : _act)));
      case PluginRender.markdown:
        if (text.trim().isEmpty) return _empty(text);
        return RefreshIndicator(
          onRefresh: _refresh,
          child: Markdown(data: text, selectable: true, padding: const EdgeInsets.all(20), onTapLink: (_, href, __) {
            final u = href == null ? null : Uri.tryParse(href);
            if (u != null && (u.scheme == 'http' || u.scheme == 'https')) {
              launchUrl(u, mode: LaunchMode.externalApplication).catchError((Object _) => false);
            }
          }),
        );
      case PluginRender.files:
        final files = parsePluginFiles(text);
        if (files == null) return ListView(children: const [ErrorBanner('The plugin did not print a list of files.')]);
        if (files.isEmpty) return _empty('');
        final k = Tokens.of(context);
        return RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(padding: const EdgeInsets.all(20), children: [
            BorderedList(children: [
            for (final f in files)
              OptionRow(
                leading: Icon(
                    f.url == null ? Icons.description_outlined : isArtifactLink(f.url!) ? Icons.web_asset_outlined : Icons.open_in_new,
                    size: 20),
                title: Text(f.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(f.path != null ? displayPath(f.path!) : '${f.url}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: metaText(context, color: k.muted)),
                onTap: () => f.path != null ? _open(f.path!) : openLink(context, f.url!, title: f.label),
              ),
            ]),
          ]),
        );
    }
  }

  /// Nothing to show: "Nothing here yet", or for a url tab the words the command printed instead of a page.
  Widget _empty(String text) {
    final said = text.trim();
    return ListView(children: [PanelEmpty(said.isEmpty || widget.item.tab.render != PluginRender.url ? 'Nothing here yet' : said)]);
  }
}

/// What an agent's plugin tabs are told: its rig, its project folder (the one its rig or its cwd is listed under), cwd, session
/// and log. A log the daemon did not report is found on the host by the chat's own locator (see [agentLocateTranscript]).
Map<String, String> agentPluginEnv(Host host, Seat seat) {
  final feed = fleet.feedFor(host);
  final rig = seat.rigId.isEmpty ? null : feed.rigs.where((r) => r.rig.id == seat.rigId).firstOrNull?.rig.name;
  final project = seat.rigId.isEmpty ? null : feed.projects.where((p) => p.rigs.any((r) => r.rig.id == seat.rigId)).firstOrNull?.path;
  return pluginEnv(host, PluginScreen.agent,
      rig: rig, project: project ?? seat.cwd, cwd: seat.cwd, session: seat.sessionName ?? seat.resumeToken, transcript: seat.transcriptPath);
}

String? agentLocateTranscript(Seat seat) => seat.transcriptPath == null && seat.isClaude ? locateLogScript(seat) : null;

/// The project folder [rigId] is listed under on [host], if the feed has it.
String? projectPathOfRig(Host host, String rigId) =>
    fleet.feedFor(host).projects.where((p) => p.rigs.any((r) => r.rig.id == rigId)).firstOrNull?.path;

/// What a rig's plugin tabs are told: the rig, its project folder (else the folder its first agent runs in), and that folder as
/// cwd: a worktree rig's branch lives there, while the project root is on main.
Map<String, String> rigPluginEnv(Host host, Rig rig, List<Seat> seats) {
  final cwd = seats.map((s) => s.cwd).whereType<String>().firstOrNull;
  return pluginEnv(host, PluginScreen.rig, rig: rig.name, project: projectPathOfRig(host, rig.id) ?? cwd, cwd: cwd);
}

/// What a project's plugin tabs are told: its folder.
Map<String, String> projectPluginEnv(Host host, String path) => pluginEnv(host, PluginScreen.project, project: path);

/// What a host's plugin tabs are told: the host's name.
Map<String, String> hostPluginEnv(Host host) => pluginEnv(host, PluginScreen.host);

/// The tab id a screen's strip uses for a plugin's tab; a built-in tab's id never starts with it.
String pluginTabId(PluginTabRef r) => 'plugin:${r.key}';

/// A plugin's host tab on its own page (the host has no tab strip: its plugin tabs are rows that open here).
class PluginTabPage extends StatelessWidget {
  const PluginTabPage({super.key, required this.host, required this.item, required this.env});
  final Host host;
  final PluginTabRef item;
  final Map<String, String> env;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(children: [
          PageHeader(title: item.title, host: host, subtitle: Text(item.plugin.title, style: metaText(context)), compact: true),
          Expanded(child: PluginTabView(host: host, item: item, env: env)),
        ]),
      );
}

/// The reorder of a screen's tab bar: [plugins] are its last tabs, and moving one is kept with [host], per screen. [after]
/// gets their keys in the new order (for a bar that remembers its tab by place).
({int count, void Function(int from, int to) move})? pluginReorder(
        BuildContext context, Host? host, PluginScreen screen, List<PluginTabRef> plugins, {void Function(List<String> keys)? after}) =>
    host == null
        ? null
        : (
            count: plugins.length,
            move: (from, to) {
              final keys = [for (final t in plugins) t.key];
              keys.insert(to, keys.removeAt(from));
              host.pluginOrder[screen.name] = keys;
              AppScope.read(context).save();
              pluginStore.changed();
              after?.call(keys);
            },
          );

/// The host editor's Plugins section: a row for each tab the host's plugins show on the host screen. Nothing when there are none.
class HostPluginTabs extends StatelessWidget {
  const HostPluginTabs({super.key, required this.host});
  final Host host;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: pluginStore,
        builder: (context, _) {
          final tabs = pluginStore.tabsFor(host, PluginScreen.host);
          if (tabs.isEmpty) return const SizedBox.shrink();
          Widget row(PluginTabRef t) => OptionRow(
                title: Text(t.title),
                subtitle: Text(t.plugin.title),
                trailing: const Icon(Icons.chevron_right, size: 20),
                onTap: () => Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => PluginTabPage(host: host, item: t, env: hostPluginEnv(host)))),
              );
          // The host screen has rows, not a tab bar: they are dragged the same way.
          final reorder = pluginReorder(context, host, PluginScreen.host, tabs)!;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SectionLabel('Plugins'),
            BorderedList(children: [
              ReorderableListView(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                onReorderItem: reorder.move,
                children: [
                  for (final (i, t) in tabs.indexed)
                    Material(
                      key: ValueKey(t.key),
                      color: Colors.transparent,
                      child: isDesktop
                          ? ReorderableDragStartListener(index: i, child: row(t))
                          : ReorderableDelayedDragStartListener(index: i, child: row(t)),
                    ),
                ],
              ),
            ]),
            const SizedBox(height: 18),
          ]);
        },
      );
}
