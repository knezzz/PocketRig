import 'package:flutter/material.dart';

import '../data/chat_cache.dart';
import '../data/fleet.dart' show HostFeed;
import '../models.dart';
import '../data/host_store.dart' show isDesktop;
import 'agent_panels.dart' show DockTab, openDockTab, PanelArtifacts, PanelFiles, PanelImages, artifactsOf, filesOf, isPanelMedia, seatMedia, takePanelsOpenedAt;
import 'agent_panels_live.dart';
import 'subagent_open.dart';
import 'artifact_viewer.dart';
import 'chat/media_view.dart';
import 'chat/session_pills.dart';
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
    return StreamBuilder<List<RigMedia>>(
      stream: _media,
      builder: (context, snap) {
        final all = snap.data ?? const <RigMedia>[];
        final feed = panelFeed(context);
        return ListenableBuilder(listenable: feed ?? ValueNotifier(0), builder: (context, _) => _strip(context, all, feed));
      },
    );
  }

  Widget _strip(BuildContext context, List<RigMedia> all, HostFeed? feed) {
        final files = filesOf(all).length, images = all.where(isPanelMedia).length, docs = artifactsOf(all).length;
        final subs = subagentsIn(feed, widget.seat).length, shells = shellCountIn(feed, widget.seat);
        if (files + images + docs + subs + shells == 0) return const SizedBox.shrink();
        // The phone: the sheet. The Mac: the chip's tab in the dock (or its narrow-window overlay); the sheet only when the person
        // closed the dock. The dock has no Subagents or Shells tab: Info lists them under "Running here".
        void open([DockTab dock = DockTab.info, int sheetTab = 0]) {
          if (!isDesktop) {
            showPanelsSheet(context, widget.seat, all);
          } else if (!openDockTab(dock)) {
            showPanelsSheet(context, widget.seat, all, sheetTab);
          }
        }
        final k = Tokens.of(context);
        // Running kinds are tinted like the chat's: mint subagents, cyan shells.
        SessionPill pill(int n, String one, String many, DockTab dock, int sheetTab, {IconData? icon, Status? running, Color? color}) => SessionPill(
            label: '$n ${n == 1 ? one : many}',
            spoken: '$n ${n == 1 ? one : many}',
            icon: icon,
            leading: running == null ? null : StatusShape(running, size: 8, semantics: false),
            tint: color?.withValues(alpha: 0.13),
            textColor: color,
            bold: color != null,
            onTap: () => open(dock, sheetTab));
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
            if (files > 0) pill(files, 'file', 'files', DockTab.files, 0),
            if (images > 0) pill(images, 'image', 'images & videos', DockTab.images, 1, icon: Icons.photo_library_outlined),
            if (docs > 0) pill(docs, 'artifact', 'artifacts', DockTab.artifacts, 2, icon: Icons.web_asset),
            if (subs > 0) pill(subs, 'subagent', 'subagents', DockTab.info, 3, running: Status.working, color: k.added),
            if (shells > 0) pill(shells, 'shell', 'shells', DockTab.info, 4, running: Status.shell, color: k.shell),
          ])),
        );
  }
}

/// The panels as a bottom sheet with a tab each: Files (the file edits) and Images.
Future<void> showPanelsSheet(BuildContext context, Seat seat, List<RigMedia> all, [int initialTab = 0]) {
  final files = filesOf(all), docs = artifactsOf(all);
  final images = [for (final m in all) if (isPanelMedia(m)) m];
  final newSince = takePanelsOpenedAt(seat); // what the agent wrote since these panels were last shown reads "new"
  final nav = Navigator.of(context);
  final feed = panelFeed(context);
  var tab = initialTab;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheet) => StatefulBuilder(
      builder: (sheet, setTab) => SizedBox(
        height: MediaQuery.sizeOf(sheet).height * 0.6,
        child: Column(children: [
          ListenableBuilder(
            listenable: feed ?? ValueNotifier(0),
            builder: (context, _) => TabStrip<int>(
              values: const [0, 1, 2, 3, 4],
              labels: ['Files ${files.length}', 'Images ${images.length}', 'Artifacts ${docs.length}', 'Subagents ${subagentsIn(feed, seat).length}', 'Shells ${shellCountIn(feed, seat)}'],
              selected: tab,
              onChanged: (i) => setTab(() => tab = i),
              semanticLabel: 'Agent panels',
            ),
          ),
          Expanded(
            child: IndexedStack(index: tab, children: [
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
              PanelArtifacts(docs: docs, cwd: seat.cwd, newSince: newSince),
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
      ),
    ),
  );
}
