import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/host_store.dart' show isDesktop;
import 'package:url_launcher/url_launcher.dart';

import '../../data/agent_jobs.dart';
import '../../data/chat_cache.dart';
import '../../data/fleet.dart' show fleet;
import '../../main.dart';
import '../../models.dart';
import '../../ssh/ssh_exec.dart';
import '../artifact_viewer.dart';
import '../chat/media_view.dart';
import '../common.dart';
import '../kit.dart' show PageHeader;
import '../status_shape.dart';
import '../page_column.dart' show capWidth;
import '../theme.dart';

/// The team's Output tab: what its agents changed (files), made (images, artifacts) and run (shells), each in a card that opens and
/// closes. Files and images are what the phone's chat cache holds for the team's chats; shells are the processes the host feed last saw.
class OutputTab extends StatefulWidget {
  const OutputTab({super.key, required this.rigId, this.seats = const [], this.agent, this.section});
  final String rigId;
  final List<Seat> seats;

  /// Only this agent's output (its chat's chips open it): the cached chat's media and its own shells.
  final Seat? agent;

  /// The card to open and scroll to ('Files changed', 'Images', ...); the rest keep their usual state.
  final String? section;

  @override
  State<OutputTab> createState() => _OutputTabState();
}

class _OutputTabState extends State<OutputTab> {
  Stream<List<RigMedia>>? _media, _artifacts;
  Host? _host;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final cache = chatCache;
      if (!mounted || cache == null) return;
      final host = AppScope.read(context).active;
      if (host != null) {
        _host = host;
        setState(() {
          final a = widget.agent;
          if (a != null) {
            final mine = cache.watchChatMedia(host.id, chatKey(a)).asBroadcastStream();
            _media = mine.map((l) => [for (final m in l) if (m.kind != 'artifact') m]);
            _artifacts = mine.map((l) => [for (final m in l) if (m.kind == 'artifact') m]);
          } else {
            _media = cache.watchRigMedia(host.id, widget.rigId);
            _artifacts = cache.watchRigMedia(host.id, widget.rigId, artifacts: true);
          }
        });
      }
    });
  }

  /// Images and videos are indexed from names in chat text, so some never existed: one batched check hides those
  /// confirmed missing. Everything shows until then, and a failed check leaves everything shown.
  final _checked = <String>{}, _gone = <String>{};
  bool _checking = false;
  DateTime? _failedAt;

  Future<void> _verify(List<RigMedia> all) async {
    final host = _host;
    final todo = [
      for (final m in all)
        if ((m.kind == 'image' || m.kind == 'video') && !_checked.contains(m.ref)) m.ref
    ];
    if (_checking || host == null || todo.isEmpty) return;
    if (_failedAt case final t? when DateTime.now().difference(t) < const Duration(seconds: 30)) return;
    _checking = true;
    SshExec? ssh;
    try {
      ssh = await SshExec.connect(host);
      final ok = await ssh.readable(todo);
      _checked.addAll(todo);
      if (mounted) setState(() => _gone.addAll(todo.where((r) => !ok.contains(r))));
    } catch (_) {
      _failedAt = DateTime.now(); // stays shown; a build after the pause tries again
    } finally {
      ssh?.close();
      _checking = false;
    }
  }

  /// The Mac's split view is showing (a file opens beside the list, not over it), and the file chosen there.
  bool _split = false;
  RigMedia? _sel;

  void _open(RigMedia m) {
    if (_split && m.kind != 'artifact') return setState(() => _sel = m);
    switch (m.kind) {
      case 'image' || 'video':
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => MediaViewer(paths: [m.ref])));
      case 'artifact':
        launchUrl(Uri.parse(m.ref), mode: LaunchMode.externalApplication);
      default:
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ArtifactViewer(path: m.ref)));
    }
  }

  /// A file's path under the checkout of the agent (or team seat) it is in; the whole path when it is under none.
  String _rel(String ref) {
    for (final cwd in [for (final s in widget.agent != null ? [widget.agent!] : widget.seats) s.cwd]) {
      if (cwd != null && cwd.isNotEmpty && ref.startsWith('$cwd/')) return ref.substring(cwd.length + 1);
    }
    return ref;
  }

  /// Who made it: the chat's agent, `r-conveyor/lead` → lead.
  String _who(RigMedia m) => m.chatKey.contains('/') ? m.chatKey.substring(m.chatKey.indexOf('/') + 1) : m.chatKey;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final host = AppScope.of(context).active;
    return StreamBuilder<List<RigMedia>>(
      stream: _media,
      builder: (context, mediaSnap) => StreamBuilder<List<RigMedia>>(
        stream: _artifacts,
        builder: (context, artSnap) {
          final all = mediaSnap.data ?? const <RigMedia>[];
          if (all.isNotEmpty) scheduleMicrotask(() => _verify(all));
          final shown = [for (final m in all) if (!_gone.contains(m.ref)) m];
          final files = [for (final m in shown) if (m.kind == 'file') m];
          final images = [for (final m in shown) if (m.kind == 'image' || m.kind == 'video') m];
          final arts = artSnap.data ?? const <RigMedia>[];
          return ListenableBuilder(
            listenable: host == null ? ValueNotifier(0) : fleet.feedFor(host),
            builder: (context, _) {
              final feed = host == null ? null : fleet.feedFor(host);
              final shells = [
                for (final s in widget.agent != null ? [widget.agent!] : widget.seats)
                  if (s.sessionName != null)
                    for (final j in (feed?.jobs[s.sessionName] ?? const <AgentJob>[]).where((j) => j.isShell)) (s, j)
              ];
              Widget media(RigMedia m, IconData icon, {bool last = false}) => _Row(
                    leading: Icon(icon, size: 18, color: k.muted),
                    title: m.kind == 'file'
                        ? _StartEllipsis(_rel(m.ref), mono(context, size: 14, color: k.ink))
                        : Text(m.name ?? m.ref.split('/').last,
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w500, color: k.ink)),
                    sub: '${_who(m)} · ${ago(m.touchedAt)}',
                    last: last,
                    onTap: () => _open(m),
                  );
              final list = ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 24), children: [
                _Section('Files changed', files.length, focus: widget.section == 'Files changed', [
                  for (final (i, m) in files.indexed) media(m, Icons.description_outlined, last: i == files.length - 1),
                ], empty: 'No files changed yet'),
                const SizedBox(height: 12),
                _Section('Images', images.length, focus: widget.section == 'Images', [
                  for (final (i, m) in images.indexed)
                    _Row(
                      leading: SizedBox(width: 36, height: 36, child: MediaTile(m.ref, key: ValueKey(m.ref), size: 36, onOpen: () => _open(m))),
                      title: Text(m.name ?? m.ref.split('/').last, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w500, color: k.ink)),
                      sub: '${_who(m)} · ${ago(m.touchedAt)}',
                      last: i == images.length - 1,
                      onTap: () => _open(m),
                    ),
                ], empty: 'No images yet'),
                const SizedBox(height: 12),
                _Section('Artifacts', arts.length, focus: widget.section == 'Artifacts', [
                  for (final (i, m) in arts.indexed) media(m, Icons.language, last: i == arts.length - 1),
                ], open: false, empty: 'No artifacts yet'),
                const SizedBox(height: 12),
                _Section('Shells', shells.length, focus: widget.section == 'Shells', [
                  for (final (i, (s, j)) in shells.indexed)
                    _Row(
                      leading: j.state == 'running' ? const StatusShape(Status.shell, size: 16) : const StatusShape(Status.idle, size: 16),
                      title: Text(j.short, maxLines: 1, overflow: TextOverflow.ellipsis, style: mono(context, size: 14, color: k.ink)),
                      subColor: j.state == 'running' ? Status.shell.color(k) : null,
                      sub: '${j.state == 'running' ? 'Running' : 'Idle'} · started by ${s.logicalId.split('.').last} · ${agoPhrase(appNow().subtract(j.elapsed))}',
                      last: i == shells.length - 1,
                    ),
                ], empty: 'No shells running'),
              ]);
              // A wide Mac window: the list at the left (360), the chosen file's preview taking the rest.
              return LayoutBuilder(builder: (context, box) {
                _split = isDesktop && box.maxWidth >= 900;
                if (!_split) return Align(alignment: Alignment.topLeft, child: ConstrainedBox(constraints: BoxConstraints(maxWidth: capWidth(760)), child: list));
                final sel = _sel;
                return Row(children: [
                  SizedBox(width: 360, child: list),
                  VerticalDivider(width: 1, color: k.divider),
                  Expanded(
                    child: sel == null
                        ? Center(child: Text('Choose a file to preview it here', style: TextStyle(color: k.muted)))
                        : sel.kind == 'image' || sel.kind == 'video'
                            ? MediaViewer(key: ValueKey(sel.ref), paths: [sel.ref])
                            : ArtifactViewer(key: ValueKey(sel.ref), path: sel.ref),
                  ),
                ]);
              });
            },
          );
        },
      ),
    );
  }
}

/// A card that opens and closes: a 52 px header with its chevron, title and count, then the rows under a line.
class _Section extends StatefulWidget {
  const _Section(this.title, this.count, this.rows, {this.open = true, this.focus = false, required this.empty});
  final String title, empty;
  final int count;
  final List<Widget> rows;
  final bool open;

  /// Asked for: open, and scrolled into view once.
  final bool focus;

  @override
  State<_Section> createState() => _SectionState();
}

class _SectionState extends State<_Section> {
  late bool _open = widget.open || widget.focus;

  @override
  void initState() {
    super.initState();
    if (widget.focus) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? Scrollable.ensureVisible(context, duration: Duration.zero) : null);
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return Material(
      color: k.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(side: BorderSide(color: k.border), borderRadius: BorderRadius.circular(kPanelRadius)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          button: true,
          expanded: _open,
          label: '${widget.title}, ${widget.count}',
          excludeSemantics: true,
          onTap: () => setState(() => _open = !_open),
          child: InkWell(
            onTap: () => setState(() => _open = !_open),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(children: [
                  Icon(_open ? Icons.expand_more : Icons.chevron_right, size: 18, color: k.muted),
                  const SizedBox(width: 10),
                  Expanded(child: Text(widget.title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: k.ink))),
                  Text('${widget.count}', style: TextStyle(fontSize: kText, color: k.muted)),
                ]),
              ),
            ),
          ),
        ),
        if (_open)
          DecoratedBox(
            decoration: BoxDecoration(border: Border(top: BorderSide(color: k.border))),
            child: widget.count == 0
                ? Padding(padding: const EdgeInsets.all(16), child: Text(widget.empty, style: metaText(context, color: k.muted)))
                : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: widget.rows),
          ),
      ]),
    );
  }
}

/// One output row: a mark, the name, a muted line under it, a line under the row unless it is [last].
class _Row extends StatelessWidget {
  const _Row({required this.leading, required this.title, required this.sub, this.subColor, this.onTap, this.last = false});
  final Widget leading, title;
  final String sub;
  final Color? subColor;
  final VoidCallback? onTap;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(children: [
          leading,
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              title,
              Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: metaText(context, color: subColor ?? k.muted)),
            ]),
          ),
        ]),
      ),
    );
    final shown = DecoratedBox(decoration: BoxDecoration(border: last ? null : Border(bottom: BorderSide(color: k.divider))), child: row);
    return onTap == null ? shown : InkWell(onTap: onTap, child: shown);
  }
}

/// An agent's output as a page of its own (its chat's file and image chips): the same cards as the team's Output tab, only
/// this agent's, opened on [section].
void openOutput(BuildContext context, Seat seat, String section) => Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => Scaffold(
            body: Column(children: [
          PageHeader(inColumn: true, title: '${seat.logicalId.split('.').last} · Output'),
          Expanded(child: OutputTab(rigId: seat.rigId, agent: seat, section: section)),
        ]))));

/// A path that does not fit loses its start ('…/ui/project_icon.dart'), so the file name stays.
class _StartEllipsis extends StatelessWidget {
  const _StartEllipsis(this.text, this.style);
  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        bool fits(String t) => (TextPainter(text: TextSpan(text: t, style: style), maxLines: 1, textDirection: TextDirection.ltr)..layout())
                .width <=
            box.maxWidth;
        var shown = text;
        if (!fits(text)) {
          var lo = 0, hi = text.length; // the most characters from the end that fit with the …
          while (lo < hi) {
            final mid = (lo + hi + 1) ~/ 2;
            fits('…${text.substring(text.length - mid)}') ? lo = mid : hi = mid - 1;
          }
          shown = '…${text.substring(text.length - lo)}';
        }
        return Text(shown, maxLines: 1, softWrap: false, style: style, semanticsLabel: text);
      });
}
