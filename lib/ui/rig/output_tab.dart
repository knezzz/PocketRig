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
  final _subs = <StreamSubscription<List<RigMedia>>>[];
  List<RigMedia> _all = const [], _arts = const [];
  Host? _host;
  Listenable? _feed;

  /// The lists still to arrive: a section asked for is scrolled to once the rows above it are in.
  int _waiting = 1;

  /// The team page keeps this tab in an IndexedStack with TickerMode off while another tab shows. Hidden, the tab only
  /// stores what arrives: it keeps the last view it built (or none yet) and builds again when shown.
  bool _visible = false;
  Widget? _built;

  void _changed() {
    if (mounted && _visible) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final cache = chatCache;
      if (!mounted || cache == null) return;
      final host = AppScope.read(context).active;
      if (host == null) return;
      _host = host;
      void listen(Stream<List<RigMedia>> stream, void Function(List<RigMedia>) take) => _subs.add(stream.listen((l) {
            take(l);
            _changed();
          }, onError: (_) {}));
      final a = widget.agent;
      if (a != null) {
        listen(cache.watchChatMedia(host.id, chatKey(a)), (l) {
          _all = [for (final m in l) if (m.kind != 'artifact') m];
          _arts = [for (final m in l) if (m.kind == 'artifact') m];
          _waiting = 0;
        });
      } else {
        var files = false, arts = false;
        listen(cache.watchRigMedia(host.id, widget.rigId), (l) {
          _all = l;
          files = true;
          if (arts) _waiting = 0;
        });
        listen(cache.watchRigMedia(host.id, widget.rigId, artifacts: true), (l) {
          _arts = l;
          arts = true;
          if (files) _waiting = 0;
        });
      }
    });
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _feed?.removeListener(_changed);
    super.dispose();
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
      _gone.addAll(todo.where((r) => !ok.contains(r)));
      _changed();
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
    _visible = TickerMode.valuesOf(context).enabled;
    if (!_visible) return _built ?? const SizedBox.shrink();
    final k = Tokens.of(context);
    final host = AppScope.of(context).active;
    final feed = host == null ? null : fleet.feedFor(host);
    if (!identical(feed, _feed)) {
      _feed?.removeListener(_changed);
      _feed = feed?..addListener(_changed);
    }
    final all = _all;
    if (all.isNotEmpty) scheduleMicrotask(() => _verify(all));
    final shown = [for (final m in all) if (!_gone.contains(m.ref)) m];
    final files = [for (final m in shown) if (m.kind == 'file') m];
    final images = [for (final m in shown) if (m.kind == 'image' || m.kind == 'video') m];
    final arts = _arts;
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
    const gap = SliverToBoxAdapter(child: SizedBox(height: 12));
    // Slivers, so only the rows on screen are built (a team can have hundreds of files).
    final list = CustomScrollView(slivers: [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        sliver: SliverMainAxisGroup(slivers: [
          _Section('Files changed', files.length, focus: widget.section == 'Files changed', ready: _waiting == 0,
              (i) => media(files[i], Icons.description_outlined, last: i == files.length - 1), empty: 'No files changed yet'),
          gap,
          _Section('Images', images.length, focus: widget.section == 'Images', ready: _waiting == 0, (i) {
            final m = images[i];
            return _Row(
              leading: SizedBox(width: 36, height: 36, child: MediaTile(m.ref, key: ValueKey(m.ref), size: 36, onOpen: () => _open(m))),
              title: Text(m.name ?? m.ref.split('/').last, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w500, color: k.ink)),
              sub: '${_who(m)} · ${ago(m.touchedAt)}',
              last: i == images.length - 1,
              onTap: () => _open(m),
            );
          }, empty: 'No images yet'),
          gap,
          _Section('Artifacts', arts.length, focus: widget.section == 'Artifacts', ready: _waiting == 0,
              (i) => media(arts[i], Icons.language, last: i == arts.length - 1), open: false, empty: 'No artifacts yet'),
          gap,
          _Section('Shells', shells.length, focus: widget.section == 'Shells', ready: _waiting == 0, (i) {
            final (s, j) = shells[i];
            return _Row(
              leading: j.state == 'running' ? const StatusShape(Status.shell, size: 16) : const StatusShape(Status.idle, size: 16),
              title: Text(j.short, maxLines: 1, overflow: TextOverflow.ellipsis, style: mono(context, size: 14, color: k.ink)),
              subColor: j.state == 'running' ? Status.shell.color(k) : null,
              sub: '${j.state == 'running' ? 'Running' : 'Idle'} · started by ${s.logicalId.split('.').last} · ${agoPhrase(appNow().subtract(j.elapsed))}',
              last: i == shells.length - 1,
            );
          }, empty: 'No shells running'),
        ]),
      ),
    ]);
    // A wide Mac window: the list at the left (360), the chosen file's preview taking the rest.
    return _built = LayoutBuilder(builder: (context, box) {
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
  }
}

/// A card that opens and closes: a 52 px header with its chevron, title and count, then the rows under a line. A sliver:
/// its rows are built as they scroll into view.
class _Section extends StatefulWidget {
  const _Section(this.title, this.count, this.row, {this.open = true, this.focus = false, this.ready = false, required this.empty});
  final String title, empty;
  final int count;
  final Widget Function(int) row;
  final bool open;

  /// Asked for: open, and scrolled into view once, when [ready].
  final bool focus, ready;

  @override
  State<_Section> createState() => _SectionState();
}

class _SectionState extends State<_Section> {
  late bool _open = widget.open || widget.focus;
  final _header = GlobalKey();

  bool _scrolled = false;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    if (widget.focus && widget.ready && !_scrolled) {
      _scrolled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final header = _header.currentContext;
        if (header != null) Scrollable.ensureVisible(header, duration: Duration.zero);
      });
    }
    final radius = BorderRadius.circular(kCardRadius);
    final top = BorderRadius.vertical(top: radius.topLeft), bottom = BorderRadius.vertical(bottom: radius.bottomLeft);
    void toggle() => setState(() => _open = !_open);
    // Each piece is its own transparent Material, so its ink shows over the card's fill; the end ones are clipped to the corners.
    Widget piece(Widget child, BorderRadius corners) => Material(
        type: MaterialType.transparency,
        clipBehavior: corners == BorderRadius.zero ? Clip.none : Clip.antiAlias,
        borderRadius: corners == BorderRadius.zero ? null : corners,
        child: child);
    final header = piece(
      Semantics(
        key: _header,
        button: true,
        expanded: _open,
        label: '${widget.title}, ${widget.count}',
        excludeSemantics: true,
        onTap: toggle,
        child: InkWell(
          onTap: toggle,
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
      _open ? top : radius,
    );
    // The line under the header, drawn on what follows it so it takes no height.
    Widget under(Widget child) => DecoratedBox(decoration: BoxDecoration(border: Border(top: BorderSide(color: k.border))), child: child);
    // The fill behind, the border over the rows.
    return DecoratedSliver(
      position: DecorationPosition.foreground,
      decoration: ShapeDecoration(shape: RoundedRectangleBorder(side: BorderSide(color: k.border), borderRadius: radius)),
      sliver: DecoratedSliver(
        decoration: ShapeDecoration(color: k.surface, shape: RoundedRectangleBorder(borderRadius: radius)),
        sliver: SliverMainAxisGroup(slivers: [
          SliverToBoxAdapter(child: header),
          if (_open && widget.count == 0)
            SliverToBoxAdapter(child: under(Padding(padding: const EdgeInsets.all(16), child: Text(widget.empty, style: metaText(context, color: k.muted))))),
          // A section's rows are one height, the first one's: a long jump builds only the rows it lands on.
          if (_open && widget.count > 0)
            SliverPrototypeExtentList.builder(
              prototypeItem: ExcludeFocus(child: widget.row(0)), // never painted: Tab must not land on it
              itemCount: widget.count,
              itemBuilder: (context, i) => piece(i == 0 ? under(widget.row(i)) : widget.row(i), i == widget.count - 1 ? bottom : BorderRadius.zero),
            ),
        ]),
      ),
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
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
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

/// How many times a path was measured, for the tests.
@visibleForTesting
int debugPathMeasures = 0;

/// A path that does not fit loses its start ('…/ui/project_icon.dart'), so the file name stays. Measured again only when
/// the path, its style or the width changes.
class _StartEllipsis extends StatefulWidget {
  const _StartEllipsis(this.text, this.style);
  final String text;
  final TextStyle style;

  @override
  State<_StartEllipsis> createState() => _StartEllipsisState();
}

class _StartEllipsisState extends State<_StartEllipsis> {
  (String, TextStyle, double)? _of;
  String _shown = '';

  String _fit(double width) {
    final text = widget.text;
    debugPathMeasures++;
    final painter = TextPainter(maxLines: 1, textDirection: TextDirection.ltr);
    bool fits(String t) {
      painter.text = TextSpan(text: t, style: widget.style);
      painter.layout();
      return painter.width <= width;
    }

    var shown = text;
    if (!fits(text)) {
      var lo = 0, hi = text.length; // the most characters from the end that fit with the …
      while (lo < hi) {
        final mid = (lo + hi + 1) ~/ 2;
        fits('…${text.substring(text.length - mid)}') ? lo = mid : hi = mid - 1;
      }
      shown = '…${text.substring(text.length - lo)}';
    }
    painter.dispose();
    return shown;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final of = (widget.text, widget.style, box.maxWidth);
        if (of != _of) {
          _of = of;
          _shown = _fit(box.maxWidth);
        }
        return Text(_shown, maxLines: 1, softWrap: false, style: widget.style, semanticsLabel: widget.text);
      });
}
