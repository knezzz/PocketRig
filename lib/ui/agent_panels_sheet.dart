import 'dart:math' show max;

import 'package:flutter/material.dart';

import '../data/chat_cache.dart';
import '../data/fleet.dart' show HostFeed, fleet;
import '../data/plugins.dart';
import '../main.dart';
import '../models.dart';
import '../data/host_store.dart' show isDesktop;
import 'agent_panels.dart' show DockTab, openDockTab, PanelFiles, PanelImages, filesOf, hasQuestions, isPanelMedia, questionsFocus, seatMedia;
import 'agent_panels_live.dart';
import 'subagent_open.dart';
import 'artifact_viewer.dart';
import 'chat/media_view.dart';
import 'chat/session_pills.dart';
import 'plugin_tab.dart';
import 'questions_tab.dart';
import 'status_shape.dart';
import 'tab_strip.dart';
import 'theme.dart';

/// The phone's panels row, above the keys or the composer: the chat's chips ("3 files", "2 images", ...). A tap or a drag up
/// opens the sheet. Nothing when the agent has none.
class PanelsStrip extends StatefulWidget {
  const PanelsStrip({super.key, required this.seat, this.gapBelow = 0});
  final Seat seat;

  /// Space under the chips, in the ground colour: the Terminal's keys are the same fill as the chips and would touch them.
  final double gapBelow;

  @override
  State<PanelsStrip> createState() => _PanelsStripState();
}

class _PanelsStripState extends State<PanelsStrip> {
  Stream<List<RigMedia>>? _media;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _media ??= seatMedia(context, widget.seat);
  }

  @override
  Widget build(BuildContext context) {
    if (_questionsOnShow != null && _questionsOnShow == widget.seat.sessionName) {
      _questionsOnShow = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? openQuestions(context, widget.seat, focus: questionsFocus.value) : null);
    }
    return StreamBuilder<List<RigMedia>>(
      stream: _media,
      builder: (context, snap) {
        final all = snap.data ?? const <RigMedia>[];
        final feed = panelFeed(context);
        final host = AppScope.read(context).active;
        final asks = host != null && hasQuestions(widget.seat) ? SeatAsks.of(host, widget.seat.sessionName!) : null;
        return ListenableBuilder(
            listenable: Listenable.merge([if (feed != null) feed, if (asks != null) asks]),
            builder: (context, _) => _strip(context, all, feed, asks));
      },
    );
  }

  Widget _strip(BuildContext context, List<RigMedia> all, HostFeed? feed, SeatAsks? asks) {
        final files = filesOf(all).length, images = all.where(isPanelMedia).length;
        final subs = subagentsIn(feed, widget.seat).length, shells = shellCountIn(feed, widget.seat);
        final waiting = asks == null ? 0 : openAsksOf(feed, widget.seat).length;
        final questions = asks == null ? 0 : max(asks.total ?? 0, waiting);
        if (files + images + subs + shells + questions == 0) return const SizedBox.shrink();
        // The phone: the sheet. The Mac: the chip's tab in the dock (opened if closed; its narrow-window overlay when the window
        // hides it). The dock has no Subagents or Shells tab: Info lists them under "Running here".
        // The phone's sheet opens on Files, as before, for every chip but Questions.
        void open([DockTab dock = DockTab.info]) => isDesktop
            ? openDockTab(dock)
            : showPanelsSheet(context, widget.seat, all, initial: dock == DockTab.questions ? DockTab.questions : DockTab.files);
        final k = Tokens.of(context);
        // Running kinds are tinted like the chat's: mint subagents, cyan shells.
        SessionPill pill(int n, String one, String many, DockTab dock, {IconData? icon, Status? running, Color? color}) => SessionPill(
            label: '$n ${n == 1 ? one : many}',
            spoken: '$n ${n == 1 ? one : many}',
            icon: icon,
            leading: running == null ? null : StatusShape(running, size: 8, semantics: false),
            tint: color?.withValues(alpha: 0.13),
            textColor: color,
            bold: color != null,
            onTap: () => open(dock));
        // The chat's own chips, one per kind the agent has; each opens the sheet. A vertical drag up opens it too.
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onVerticalDragEnd: (d) {
            if ((d.primaryVelocity ?? 0) < -200) open();
          },
          child: Container(
              color: k.ground,
              padding: EdgeInsets.only(bottom: widget.gapBelow),
              child: SessionPills(pills: [
            if (questions > 0) questionsPill(context, widget.seat, questions, waiting),
            if (files > 0) pill(files, 'file', 'files', DockTab.files),
            if (images > 0) pill(images, 'image', 'images & videos', DockTab.images, icon: Icons.photo_library_outlined),
            if (subs > 0) pill(subs, 'subagent', 'subagents', DockTab.info, running: Status.working, color: k.added),
            if (shells > 0) pill(shells, 'shell', 'shells', DockTab.info, running: Status.shell, color: k.shell),
          ])),
        );
  }
}

/// The panels as a bottom sheet with a tab each: Questions (an agent in a team), Files, Images, Subagents, Shells, then the
/// host's plugin tabs. [initial]: the tab it opens on (Info has none here: Files).
Future<void> showPanelsSheet(BuildContext context, Seat seat, List<RigMedia> all, {DockTab initial = DockTab.files}) {
  final files = filesOf(all);
  final images = [for (final m in all) if (isPanelMedia(m)) m];
  final nav = Navigator.of(context);
  final feed = panelFeed(context);
  final host = AppScope.read(context).active;
  final q = host != null && hasQuestions(seat);
  final first = q ? 1 : 0;
  var tab = initial == DockTab.questions && q ? 0 : initial == DockTab.images ? first + 1 : first;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheet) => StatefulBuilder(
      builder: (sheet, setTab) => ListenableBuilder(
        listenable: pluginStore,
        // The sheet's built-in tabs, then the host's plugin tabs: one list, as in the Mac's dock.
        builder: (context, _) {
          final plugins = host == null ? const <PluginTabRef>[] : pluginStore.tabsFor(host, PluginScreen.agent);
          final builtin = first + 4;
          if (tab >= builtin + plugins.length) tab = 0; // a plugin turned off while its tab was open
          final plugin = tab >= builtin && host != null ? plugins[tab - builtin] : null;
          return SizedBox(
            height: MediaQuery.sizeOf(sheet).height * 0.6,
            child: Column(children: [
              ListenableBuilder(
                listenable: feed ?? ValueNotifier(0),
                builder: (context, _) => TabStrip<int>(
                  values: [for (var i = 0; i < builtin + plugins.length; i++) i],
                  labels: [
                    if (q) 'Questions ${max(SeatAsks.of(host, seat.sessionName!).total ?? 0, openAsksOf(feed, seat).length)}',
                    'Files ${files.length}',
                    'Images ${images.length}',
                    'Subagents ${subagentsIn(feed, seat).length}',
                    'Shells ${shellCountIn(feed, seat)}',
                    for (final p in plugins) p.title,
                  ],
                  leading: [if (q && openAsksOf(feed, seat).isNotEmpty) const StatusShape(Status.needsYou, size: 10, semantics: false)],
                  spoken: [if (q) questionsSpoken(SeatAsks.of(host, seat.sessionName!).total ?? 0, openAsksOf(feed, seat).length)],
                  selected: tab,
                  onChanged: (i) => setTab(() => tab = i),
                  semanticLabel: 'Agent panels',
                  reorder: pluginReorder(context, host, PluginScreen.agent, plugins,
                      after: (keys) => plugin == null ? null : setTab(() => tab = builtin + keys.indexOf(plugin.key))),
                ),
              ),
              Expanded(
                child: plugin != null
                    ? PluginTabView(
                        key: ValueKey('${chatKey(seat)}|${plugin.key}'),
                        host: host!,
                        item: plugin,
                        env: agentPluginEnv(host, seat),
                        locateTranscript: agentLocateTranscript(seat),
                        onOpenFile: (_, path) {
                          Navigator.pop(sheet);
                          nav.push(MaterialPageRoute<void>(builder: (_) => ArtifactViewer(path: path)));
                        })
                    : IndexedStack(index: tab, children: [
                        if (q)
                          ValueListenableBuilder<String?>(
                            valueListenable: questionsFocus,
                            builder: (context, focus, _) => QuestionsPanel(host: host, seat: seat, feed: feed, focus: focus),
                          ),
                        PanelFiles(files: files, cwd: seat.cwd, onOpen: (m) {
                          Navigator.pop(sheet);
                          nav.push(MaterialPageRoute<void>(builder: (_) => ArtifactViewer(path: m.ref)));
                        }),
                        PanelImages(images: images, onOpen: (m) {
                          Navigator.pop(sheet);
                          final paths = [for (final i in images) i.ref];
                          nav.push(MaterialPageRoute<void>(
                              builder: (_) => MediaViewer(paths: paths, initial: paths.indexOf(m.ref), seat: seat)));
                        }),
                        ListenableBuilder(
                          listenable: feed ?? ValueNotifier(0),
                          builder: (context, _) => SingleChildScrollView(
                            child: SubagentsList(
                              parent: seat,
                              subagents: subagentsIn(feed, seat),
                              onOpen: (sub) {
                                Navigator.pop(sheet);
                                nav.push(MaterialPageRoute<void>(builder: (_) => subagentScreen(seat, sub)));
                              },
                            ),
                          ),
                        ),
                        SingleChildScrollView(child: ShellsList(seat: seat, padding: const EdgeInsets.all(12))),
                      ]),
              ),
            ]),
          );
        },
      ),
    ),
  );
}

/// Shows [seat]'s Questions tab, scrolled to [focus] (an ask's request id): the Mac's dock, the phone's panels sheet.
Future<void> openQuestions(BuildContext context, Seat seat, {String? focus}) async {
  questionsFocus.value = focus;
  if (isDesktop) return openDockTab(DockTab.questions);
  final all = await seatMedia(context, seat)?.first.timeout(const Duration(seconds: 1), onTimeout: () => const []) ?? const <RigMedia>[];
  if (context.mounted) await showPanelsSheet(context, seat, all, initial: DockTab.questions);
}

/// The phone: the agent whose page, when it next shows, opens its panels sheet on Questions.
String? _questionsOnShow;

/// Open agent on an ask's card: [seat]'s page opens on its Questions tab, scrolled to [focus]. Call it before the page is
/// pushed: the Mac's dock switches now; the phone's strip opens the sheet once the page is up.
void questionsOnOpen(Seat seat, String? focus) {
  if (!hasQuestions(seat)) return;
  questionsFocus.value = focus;
  if (isDesktop) {
    openDockTab(DockTab.questions);
  } else {
    _questionsOnShow = seat.sessionName;
  }
}

/// The phone's "25 questions" pill, the first over the message field: the amber mark while [waiting] > 0. It opens the
/// panels sheet on Questions.
SessionPill questionsPill(BuildContext context, Seat seat, int asked, int waiting) {
  final n = max(asked, waiting);
  return SessionPill(
    label: '$n ${n == 1 ? 'question' : 'questions'}',
    spoken: questionsSpoken(asked, waiting),
    leading: waiting > 0 ? const StatusShape(Status.needsYou, size: 8, semantics: false) : null,
    onTap: () => openQuestions(context, seat),
  );
}

/// [seat]'s Questions pill for a row of pills on the phone, kept current as its asks change; null for an agent with no
/// Questions tab, on the Mac (the dock has the tab), or when it has asked nothing.
Widget? questionsPillFor(BuildContext context, Seat seat) {
  final host = AppScope.read(context).active;
  if (isDesktop || host == null || !hasQuestions(seat)) return null;
  final asks = SeatAsks.of(host, seat.sessionName!), feed = fleet.feedFor(host);
  if (max(asks.total ?? 0, openAsksOf(feed, seat).length) == 0) return null;
  return ListenableBuilder(
    listenable: Listenable.merge([asks, feed]),
    builder: (context, _) {
      final waiting = openAsksOf(feed, seat).length;
      return max(asks.total ?? 0, waiting) == 0 ? const SizedBox.shrink() : questionsPill(context, seat, asks.total ?? 0, waiting);
    },
  );
}
