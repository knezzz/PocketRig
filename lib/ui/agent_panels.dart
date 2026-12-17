import 'rig/seat_queue.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:path_provider/path_provider.dart';

import '../data/chat_cache.dart';
import '../main.dart';
import '../models.dart';
import 'agent_panels_live.dart';
import '../data/plugins.dart';
import 'artifact_viewer.dart';
import 'chat/media_view.dart';
import '../data/fleet.dart' show HostFeed;
import '../data/host_store.dart' show isDesktop;
import 'kit.dart' show OptionRow, SectionLabel, panelRouteName, pageHasBack;
import 'plugin_tab.dart';
import 'progress_bar.dart' show ContextBar;
import 'questions_tab.dart';
import 'status_shape.dart';
import 'tab_strip.dart';
import 'reveal.dart';
import 'theme.dart';

/// The dock's tabs: Info (context, and what runs here), then what the agent's tool calls changed and made, then the tabs of the
/// host's plugins ([DockTab.plugin]).
@immutable
class DockTab {
  const DockTab._(this.id);
  final String id;
  static const info = DockTab._('info'), questions = DockTab._('questions'), files = DockTab._('files'), images = DockTab._('images');
  static const builtins = [info, questions, files, images];

  /// A plugin's tab, by its `pluginId/tabId` key.
  factory DockTab.plugin(String key) => DockTab._('plugin:$key');

  @override
  bool operator ==(Object other) => other is DockTab && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// Whether the dock is open and how wide. One layout for every agent, kept in a small file like the other app settings.
@immutable
class PanelLayout {
  const PanelLayout({this.open = true, this.width = 320});
  final bool open;

  /// The dock's width, dragged at its left edge.
  final double width;
  static const minWidth = 220.0, maxWidth = 900.0;

  PanelLayout copyWith({bool? open, double? width}) =>
      PanelLayout(open: open ?? this.open, width: (width ?? this.width).clamp(minWidth, maxWidth));

  Map<String, Object> toJson() => {'open': open, 'width': width};

  static PanelLayout fromJson(Map<String, dynamic> j) => PanelLayout(
      open: j['open'] as bool? ?? true,
      width: ((j['width'] as num?)?.toDouble() ?? 320).clamp(PanelLayout.minWidth, PanelLayout.maxWidth));
}

final agentPanels = ValueNotifier<PanelLayout>(const PanelLayout());

/// The dock's tab, one for every dock (like [agentPanels]): the chips above the composer set it.
final agentDockTab = ValueNotifier<DockTab>(DockTab.info);

/// The ask the Questions tab scrolls to (Open agent on its card), by request id; null for none.
final questionsFocus = ValueNotifier<String?>(null);

/// Whether [seat] has a Questions tab: only an agent in a team, which has a queue to send asks through.
bool hasQuestions(Seat seat) => seat.rigId.isNotEmpty && seat.sessionName != null;

/// The least width the conversation or terminal beside the dock needs (about 70 terminal columns, a chat column you can read).
/// When the area leaves it less than this with the dock's width taken off, the dock hides itself.
const agentMainMinWidth = 560.0;

/// Whether the dock is hidden for want of room, and whether the person opened it anyway while narrow. A layout decision, not
/// their choice: the saved [agentPanels] open/width are never touched by it. Set by [PanelPreviewHost], read by the toggle.
final agentPanelsNarrow = ValueNotifier<bool>(false);
final agentPanelsPeek = ValueNotifier<bool>(false);

/// Whether the dock shows now: the saved choice, or while narrow only a peek the person asked for.
bool agentPanelsShown() => agentPanelsNarrow.value ? agentPanelsPeek.value : agentPanels.value.open;

/// Shows [tab] in the dock: opens the dock when the person had closed it, or its overlay (the peek) when the window is too
/// narrow for it, which saves nothing. Already open on [tab]: it stays.
void openDockTab(DockTab tab) {
  agentDockTab.value = tab;
  if (agentPanelsNarrow.value) {
    agentPanelsPeek.value = true;
  } else if (!agentPanels.value.open) {
    setAgentPanels(agentPanels.value.copyWith(open: true));
  }
}

/// Where the layout is saved. Tests point it nowhere: real file IO never finishes under a widget test's fake clock.
Future<File?> Function() agentPanelsFile = _file;

Future<File?> _file() async {
  try {
    return File('${(await getApplicationSupportDirectory()).path}/agent-panels.json');
  } catch (_) {
    return null; // tests and platforms without a support folder: keep the default
  }
}

Future<void> loadAgentPanels() async {
  try {
    final f = await agentPanelsFile();
    if (f == null || !await f.exists()) return;
    agentPanels.value = PanelLayout.fromJson(jsonDecode(await f.readAsString()) as Map<String, dynamic>);
  } catch (_) {}
}

Future<void> _saving = Future.value();

/// Shows [layout] now and saves it after any earlier save, so quick clicks can't leave an older layout on disk.
Future<void> setAgentPanels(PanelLayout layout) {
  agentPanels.value = layout;
  return _saving = _saving.then((_) async {
    try {
      await (await agentPanelsFile())?.writeAsString(jsonEncode(layout.toJson()));
    } catch (_) {}
  });
}

/// [seat]'s cached media and file edits, newest first. Null without a chat cache or a host.
Stream<List<RigMedia>>? seatMedia(BuildContext context, Seat seat) {
  final host = AppScope.read(context).active;
  return host == null ? null : chatCache?.watchChatMedia(host.id, chatKey(seat));
}

/// An image or a video: what the Images panel lists.
bool isPanelMedia(RigMedia m) => m.kind == 'image' || m.kind == 'video';

/// The files the agent wrote or edited, newest first.
List<RigMedia> filesOf(List<RigMedia> all) => [for (final m in all) if (m.kind == 'file') m];

/// The Files panel: the file edits, a row each (a tap opens it). The dock's rows are denser than the phone's.
class PanelFiles extends StatelessWidget {
  const PanelFiles({super.key, required this.files, required this.cwd, required this.onOpen, this.dense = false});
  final List<RigMedia> files;
  final String? cwd;
  final void Function(RigMedia) onOpen;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    if (files.isEmpty) return PanelEmpty('No files changed yet', dense: dense);
    return ListView(children: [
      for (final m in files)
        OptionRow(
          leading: Icon(Icons.description_outlined, size: dense ? 18 : 20),
          title: Text(m.ref.split('/').last, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(cwd != null && m.ref.startsWith('$cwd/') ? m.ref.substring(cwd!.length + 1) : displayPath(m.ref),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: mono(context, color: k.muted)),
          onTap: () => onOpen(m),
        ),
    ]);
  }
}

/// The Images panel: thumbnails (the newest 30: each is an SSH download; the viewer swipes through all of them). With
/// [heroWidth] the newest is shown that wide, the rest as thumbnails.
class PanelImages extends StatelessWidget {
  const PanelImages({super.key, required this.images, required this.onOpen, this.heroWidth, this.dense = false});
  final List<RigMedia> images;
  final void Function(RigMedia) onOpen;
  final double? heroWidth;
  final bool dense;

  // shortcut: the newest 30 only.
  static const maxThumbs = 30;

  @override
  Widget build(BuildContext context) {
    if (images.isEmpty) return PanelEmpty('No images yet', dense: dense);
    return SingleChildScrollView(
      padding: EdgeInsets.all(dense ? 8 : 12),
      child: Wrap(spacing: 8, runSpacing: 8, children: [
        for (final (i, m) in images.take(maxThumbs).indexed)
          MediaTile(m.ref, key: ValueKey(m.ref), size: i == 0 && heroWidth != null ? heroWidth! : 96, onOpen: () => onOpen(m)),
      ]),
    );
  }
}

/// A panel with nothing in it yet.
class PanelEmpty extends StatelessWidget {
  const PanelEmpty(this.text, {super.key, this.dense = false});
  final String text;
  final bool dense;

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.all(12), child: Text(text, style: TextStyle(fontSize: dense ? kSmall : kText, color: Tokens.of(context).muted)));
}

/// The agent's main area (its terminal) with the dock beside it. A dock item (artifact, file, image) opens as a preview in the
/// place of [child], not as a screen over the whole window: the dock stays open, and closing the preview brings back the same
/// [child], still mounted (so a terminal keeps its connection and scroll). The preview is a small navigator of its own, so a
/// diff opened from a file stays in the main area too; Back from the first page closes it. [seat] null: no dock.
class PanelPreviewHost extends StatefulWidget {
  const PanelPreviewHost({super.key, required this.child, required this.seat, this.focus, this.headerBack});
  final Widget child;
  final Seat? seat;

  /// The child's focus (the terminal's): taken back when the preview closes, so typing goes on without a click.
  final FocusNode? focus;

  /// Whether the screen's header above shows a Back (it closes the preview). Each header decides that by its own rule
  /// (AgentHeader: the route can pop; PageHeader: and it is not the panel's root), so the screen says; null: PageHeader's.
  final bool? headerBack;

  /// Opens [page] in the main area of the nearest host, or on the navigator when there is none (a phone's sheet).
  static void open(BuildContext context, WidgetBuilder page) {
    final host = context.getInheritedWidgetOfExactType<_PreviewScope>();
    if (host != null) {
      host.open(page);
    } else {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: page));
    }
  }

  @override
  State<PanelPreviewHost> createState() => _PanelPreviewHostState();
}

class _PanelPreviewHostState extends State<PanelPreviewHost> {
  WidgetBuilder? _page;
  GlobalKey<NavigatorState>? _nav;

  @override
  void didUpdateWidget(PanelPreviewHost old) {
    super.didUpdateWidget(old);
    // The dock went (a tile shrank) or follows another agent (the chat's pager): what it opened goes too.
    if (widget.seat == null || old.seat?.logicalId != widget.seat?.logicalId) _page = null;
  }

  void _open(WidgetBuilder page) => setState(() {
        _page = page;
        _nav = GlobalKey<NavigatorState>();
      });

  /// Closes the preview and gives the keyboard back to the child (once it is back in the focus tree).
  void _close() {
    if (!mounted) return;
    setState(() => _page = null);
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.focus?.requestFocus());
  }

  /// Back and Escape: the page on top of the preview goes first; the last one closes it.
  void _back() {
    final n = _nav?.currentState;
    if (n != null && n.canPop()) {
      n.maybePop();
    } else {
      _close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final page = _page;
    // The screen's header has a Back of its own (it closes the preview, below): then the preview shows none, one arrow in all.
    // Without one the preview keeps its own, or it could not be closed.
    final headerBack = widget.headerBack ??
        (pageHasBack(context) && !(isDesktop && ModalRoute.of(context)?.settings.name == panelRouteName));
    // Back (the header's, the shell's) closes the preview first: only a bare host lets the screen go.
    return PopScope(
      canPop: page == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: _PreviewScope(
      open: _open,
      child: CallbackShortcuts(
      bindings: {if (page != null) const SingleActivator(LogicalKeyboardKey.escape): _back},
      child: LayoutBuilder(builder: (context, box) => ListenableBuilder(
        listenable: Listenable.merge([agentPanels, agentPanelsPeek]),
        builder: (context, _) {
          final layout = agentPanels.value;
          final narrow = widget.seat != null && box.maxWidth - layout.width < agentMainMinWidth;
          _publish(narrow);
          final shown = narrow ? agentPanelsPeek.value : layout.open;
          // One tree for both cases, so the child (a terminal) is never remounted when the width crosses the threshold.
          return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: Stack(children: [
                // Laid out at the same size while hidden: the terminal does not resize, and takes no keys.
                Positioned.fill(
                  child: Offstage(
                      offstage: page != null,
                      child: ExcludeFocus(excluding: page != null, child: TickerMode(enabled: page == null, child: widget.child))),
                ),
                if (page != null)
                  Positioned.fill(
                    // The preview holds the keyboard, so Escape reaches it.
                    child: Focus(
                      autofocus: true,
                      skipTraversal: true,
                      child: Navigator(
                        key: _nav,
                        observers: [if (!headerBack) _BaseObserver(_close)],
                        onGenerateInitialRoutes: (_, __) => [
                          if (!headerBack) PageRouteBuilder<void>(pageBuilder: (_, __, ___) => const SizedBox.shrink()),
                          MaterialPageRoute<void>(builder: page),
                        ],
                      ),
                    ),
                  ),
                // Narrow and opened by the person: the dock over the content's right edge.
                if (widget.seat != null && narrow && shown)
                  Positioned(right: 0, top: 0, bottom: 0, width: layout.width.clamp(0, box.maxWidth), child: AgentPanelDock(seat: widget.seat!, shown: true)),
              ]),
            ),
            if (widget.seat != null) AgentPanelDock(seat: widget.seat!, shown: !narrow && layout.open),
          ]);
        },
      )),
    )));
  }

  /// Tells the toggle whether the dock is hidden for want of room (after this frame: it is in the header above); widening
  /// ends a peek, so the dock comes back as the person saved it.
  void _publish(bool narrow) => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (agentPanelsNarrow.value != narrow) agentPanelsNarrow.value = narrow;
        if (!narrow && agentPanelsPeek.value) agentPanelsPeek.value = false;
      });
}

class _PreviewScope extends InheritedWidget {
  const _PreviewScope({required this.open, required super.child});
  final void Function(WidgetBuilder page) open;
  @override
  bool updateShouldNotify(_PreviewScope old) => false;
}

/// Tells when the preview's navigator is back at its empty first page.
class _BaseObserver extends NavigatorObserver {
  _BaseObserver(this.onBase);
  final VoidCallback onBase;
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute?.isFirst ?? false) WidgetsBinding.instance.addPostFrameCallback((_) => onBase());
  }
}

/// The dock at the right of an agent's desktop terminal: tabs for Info (context, and what runs here), Files, Images and
/// Artifacts. Fed by the background chat sync, so it trails the agent by a sync cycle.
class AgentPanelDock extends StatefulWidget {
  const AgentPanelDock({super.key, required this.seat, this.shown});
  final Seat seat;

  /// Null: the saved open. The host says when the window's width decides instead.
  final bool? shown;

  @override
  State<AgentPanelDock> createState() => _AgentPanelDockState();
}

class _AgentPanelDockState extends State<AgentPanelDock> {
  Stream<List<RigMedia>>? _media;
  String? _key;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final key = chatKey(widget.seat);
    if (key != _key) {
      _key = key;
      _media = seatMedia(context, widget.seat);
    }
  }

  @override
  void didUpdateWidget(AgentPanelDock old) {
    super.didUpdateWidget(old);
    if (chatKey(widget.seat) != _key) didChangeDependencies();
  }

  void _open(BuildContext context, RigMedia m, List<RigMedia> items) {
    if (agentDockTab.value == DockTab.files) return PanelPreviewHost.open(context, (_) => ArtifactViewer(path: m.ref));
    final paths = [for (final i in items) i.ref];
    PanelPreviewHost.open(context, (_) => MediaViewer(paths: paths, initial: paths.indexOf(m.ref), seat: widget.seat));
  }

  Widget _info(BuildContext context, Tokens k, HostFeed? feed) {
    final s = widget.seat;
    final pct = s.contextUsedPercent;
    final subs = subagentsIn(feed, s), shells = shellCountIn(feed, s);
    final line = [
      if (s.model != null) modelLabel(s.model!),
      if (pct != null) '${pct.round()}% of context',
      if (s.inputTokens != null) '${s.inputTokens} tokens in',
    ].join(' · ');
    return ListView(children: [
      // First: what it is doing and what waits for it.
      SeatQueue(seat: s),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ContextBar(pct, height: 6),
          if (line.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(line, style: mono(context, size: kSmall, color: k.muted)),
          ],
        ]),
      ),
      if (AppScope.read(context).active case final host? when hasQuestions(s))
        ListenableBuilder(
          listenable: SeatAsks.of(host, s.sessionName!),
          builder: (context, _) {
            final open = openAsksOf(feed, s).length;
            return OptionRow(
              title: const Text('Questions'),
              subtitle: Row(children: [
                if (open > 0) ...[const StatusShape(Status.needsYou, size: 10), const SizedBox(width: 6)],
                Expanded(
                    child: Text(questionsLine(SeatAsks.of(host, s.sessionName!).total ?? 0, open),
                        style: TextStyle(fontSize: kSmall, color: k.muted))),
              ]),
              onTap: () => agentDockTab.value = DockTab.questions,
            );
          },
        ),
      const Padding(padding: EdgeInsets.fromLTRB(12, 12, 12, 0), child: SectionLabel('Running here')),
      Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Text('Subagents · ${subs.length}', style: TextStyle(fontSize: kText, color: k.ink))),
      SubagentsList(parent: s, subagents: subs),
      Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Text('Shells · $shells', style: TextStyle(fontSize: kText, color: k.ink))),
      ShellsList(seat: s),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final feed = panelFeed(context);
    // The feed's own scan feeds the Subagents and Shells lists: no loop here.
    return ListenableBuilder(
      listenable: feed ?? agentPanels,
      builder: (context, _) => ValueListenableBuilder<PanelLayout>(
        valueListenable: agentPanels,
        builder: (context, layout, _) {
          final open = widget.shown ?? layout.open;
          // A Material, not a colored box: the file rows paint their ink on it.
          final dock = Material(
            color: k.ground,
            shape: Border(left: BorderSide(color: k.border)),
            child: SizedBox(
              width: layout.width,
              child: StreamBuilder<List<RigMedia>>(
                stream: _media,
                builder: (context, snap) {
                  final all = snap.data ?? const <RigMedia>[];
                  final files = filesOf(all), images = all.where(isPanelMedia).toList();
                  final host = AppScope.read(context).active;
                  return ListenableBuilder(
                    listenable: pluginStore,
                    builder: (context, _) {
                      final plugins = host == null ? const <PluginTabRef>[] : pluginStore.tabsFor(host, PluginScreen.agent);
                      final asks = host != null && hasQuestions(widget.seat);
                      final tabs = [
                        for (final t in DockTab.builtins)
                          if (t != DockTab.questions || asks) t,
                        for (final p in plugins) DockTab.plugin(p.key)
                      ];
                      final builtins = tabs.length - plugins.length;
                      return ValueListenableBuilder<DockTab>(valueListenable: agentDockTab, builder: (context, shown, _) {
                        // A plugin turned off or removed while its tab was open: back to Info.
                        final tab = tabs.contains(shown) ? shown : DockTab.info;
                        final plugin = tab.id.startsWith('plugin:') ? plugins[tabs.indexOf(tab) - builtins] : null;
                        final seatAsks = asks ? SeatAsks.of(host, widget.seat.sessionName!) : null;
                        final open = asks ? openAsksOf(feed, widget.seat).length : 0;
                        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          ListenableBuilder(
                            listenable: seatAsks ?? agentPanels,
                            builder: (context, _) => TabStrip<DockTab>(
                            values: tabs,
                            labels: [
                              'Info',
                              if (asks) 'Questions ${max(seatAsks!.total ?? 0, open)}',
                              'Files ${files.length}',
                              'Images ${images.length}',
                              for (final p in plugins) p.title
                            ],
                            leading: [null, if (asks && open > 0) const StatusShape(Status.needsYou, size: 10, semantics: false)],
                            spoken: [null, if (asks) questionsSpoken(seatAsks!.total ?? 0, open)],
                            tabPadding: 10,
                            selected: tab,
                            onChanged: (t) => agentDockTab.value = t,
                            semanticLabel: 'Agent panels',
                            reorder: pluginReorder(context, host, PluginScreen.agent, plugins),
                          )),
                          Expanded(
                            child: plugin != null && host != null
                                ? PluginTabView(
                                    key: ValueKey('${chatKey(widget.seat)}|${plugin.key}'),
                                    host: host,
                                    item: plugin,
                                    env: agentPluginEnv(host, widget.seat),
                                    locateTranscript: agentLocateTranscript(widget.seat))
                                : tab == DockTab.questions && host != null
                                    ? ValueListenableBuilder<String?>(
                                        valueListenable: questionsFocus,
                                        builder: (context, focus, _) =>
                                            QuestionsPanel(host: host, seat: widget.seat, feed: feed, focus: focus))
                                : tab == DockTab.files
                                    ? PanelFiles(files: files, cwd: widget.seat.cwd, dense: true, onOpen: (m) => _open(context, m, files))
                                    : tab == DockTab.images
                                        ? PanelImages(
                                            images: images, dense: true, heroWidth: layout.width - 16, onOpen: (m) => _open(context, m, images))
                                        : _info(context, k, feed),
                          ),
                        ]);
                      });
                    },
                  );
                },
              ),
            ),
          );
          // The left edge drags the dock wider or narrower; the width is saved when the drag ends.
          return Reveal(open: open, axis: Axis.horizontal, alignment: Alignment.centerRight, child: Stack(clipBehavior: Clip.none, children: [
            dock,
            Positioned(
              left: -3,
              top: 0,
              bottom: 0,
              width: 8,
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeColumn,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragUpdate: (d) =>
                      agentPanels.value = agentPanels.value.copyWith(width: agentPanels.value.width - d.delta.dx),
                  onHorizontalDragEnd: (_) => setAgentPanels(agentPanels.value),
                ),
              ),
            ),
          ]));
        },
      ),
    );
  }
}

/// The header's Info button: opens the dock on its Info tab, and closes it when clicked again (open on another tab: switches to
/// Info). While the window is too narrow for the dock it opens and closes the overlay, and saves nothing.
class AgentInfoButton extends StatelessWidget {
  const AgentInfoButton({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([agentPanels, agentPanelsNarrow, agentPanelsPeek, agentDockTab]),
        builder: (_, __) {
          final on = agentPanelsShown() && agentDockTab.value == DockTab.info;
          return IconButton(
            tooltip: 'Info',
            isSelected: on,
            onPressed: () {
              if (!on) {
                openDockTab(DockTab.info);
              } else if (agentPanelsNarrow.value) {
                agentPanelsPeek.value = false;
              } else {
                setAgentPanels(agentPanels.value.copyWith(open: false));
              }
            },
            icon: const Icon(Icons.info_outline, size: 20),
          );
        },
      );
}

/// A tile's counts: how many images the agent's tools touched, files it changed and artifacts it published, each a tap that
/// opens its dock tab. Nothing at zero; no artifacts count without [artifactsTab] (the host's artifacts plugin tab).
class AgentMediaCounts extends StatelessWidget {
  const AgentMediaCounts(
      {super.key, required this.images, required this.files, this.artifacts = 0, this.artifactsTab, required this.onOpen});
  final int images, files, artifacts;
  final DockTab? artifactsTab;
  final void Function(DockTab tab) onOpen;

  /// [all]'s image, file-edit and artifact counts, as the dock's Images and Files tabs (and the artifacts plugin) count them.
  static ({int images, int files, int artifacts}) countsOf(List<RigMedia> all) =>
      (images: all.where(isPanelMedia).length, files: filesOf(all).length, artifacts: all.where((m) => m.kind == 'artifact').length);

  /// The width the counts take in a bar: per shown count an 8 gap, 4 padding each side, the 12 icon, 3, about 7 a digit (mono 11).
  static double widthOf(int images, int files, [int artifacts = 0]) =>
      [for (final n in [images, files, artifacts]) if (n > 0) 8 + 8 + 12 + 3 + 7.0 * '$n'.length].fold(0.0, (a, b) => a + b);

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    Widget count(IconData icon, int n, String spoken, DockTab tab) => Padding(
          padding: const EdgeInsets.only(left: 8),
          child: Semantics(
            button: true,
            label: '$n $spoken',
            onTap: () => onOpen(tab),
            excludeSemantics: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(kRadius),
              onTap: () => onOpen(tab),
              child: SizedBox(
                height: 24,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(icon, size: 12, color: k.muted),
                    const SizedBox(width: 3),
                    Text('$n', style: mono(context, size: kSmall, color: k.muted)),
                  ]),
                ),
              ),
            ),
          ),
        );
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (images > 0) count(Icons.photo_library_outlined, images, images == 1 ? 'image' : 'images', DockTab.images),
      if (files > 0) count(Icons.edit_note, files, files == 1 ? 'file changed' : 'files changed', DockTab.files),
      if (artifactsTab case final tab? when artifacts > 0)
        count(Icons.web_asset_outlined, artifacts, artifacts == 1 ? 'artifact' : 'artifacts', tab),
    ]);
  }
}
