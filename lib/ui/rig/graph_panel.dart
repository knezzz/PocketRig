import 'dart:async';
import '../inbox/person_reply.dart' show personReplyBoxOn;
import '../questions_tab.dart' show statusOf;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/fleet.dart';
import '../../data/needs_you.dart' show AnsweredAsk, askSig, isMissedDuty, isNotice, isUpdateItem;
import '../../main.dart' show AppScope;
import '../../models.dart';
import '../../chat/pane_preview.dart' show readPane;
import '../agent_view_switch.dart';
import '../chat_screen.dart' show ChatPage;
import '../inbox/answering.dart';
import '../inbox/needs_you_card.dart';
import '../questions_tab.dart' show SeatAsks, UpdateCard, openAsksOf, openUpdatesOf, permissionAsk;
import '../open_agents_on.dart';
import 'rig_graph.dart' show GraphSeatCard;
import '../status_shape.dart';
import '../kit.dart' show RowTile;
import '../theme.dart';

/// The graph's floating panel: a click (tap on a phone) on a seat shows its live output, read only, and when it needs you the
/// same request card as Needs you, with the same answers. One at a time: another seat moves it.
const graphPanelWidth = 352.0;

/// The panel of each overlay (the app has one: so one panel at a time).
final _entries = <OverlayState, OverlayEntry>{};

/// How much of the graph's right side the panel holds when it is docked at the window's right edge (0: it floats beside a seat, or is
/// shut). The graph page leaves that room, so no seat is under the panel.
final graphPanelDock = ValueNotifier<double>(0);

/// Shuts the panel (a no-op when none is open).
void closeGraphPanel() {
  for (final e in _entries.values) {
    e.remove();
  }
  _entries.clear();
  graphPanelDock.value = 0;
}

/// Where the floating panel sits: [here] is the clicked seat, [others] the other seats' cards, all in the overlay's coordinates. The
/// side (right or left of the seat) that covers fewer of the others, and when it still covers one, the nearest top (in steps of 16)
/// at which it covers none, if the window has room: the seats beside the opened one stay clickable. Returns the panel's top-left;
/// [docked] when every place beside the seat covers one: then it sits at the window's right edge, the full height, and the graph
/// makes room for it ([graphPanelDock]).
@visibleForTesting
({Offset at, bool docked}) placeGraphPanel({required Rect here, required List<Rect> others, required Size box, required double height, double gap = 14, double edge = 8}) {
  final maxTop = math.max(edge, box.height - height - edge);
  final wanted = here.top.clamp(edge, maxTop).toDouble();
  final rightLeft = here.right + gap, leftLeft = math.max(edge, here.left - gap - graphPanelWidth);
  final rightFits = here.right + gap + graphPanelWidth + edge <= box.width;
  // The seat itself counts ten: the panel never sits on the seat it belongs to if any other place exists.
  int covered(double left, double top) {
    final panel = Rect.fromLTWH(left, top, graphPanelWidth, height);
    return others.where(panel.overlaps).length + (panel.overlaps(here) ? 10 : 0);
  }
  // The side with room; when both have room, the one covering fewer (the right on a tie).
  final sides = [if (rightFits) rightLeft, leftLeft];
  var left = sides.first;
  for (final l in sides) {
    if (covered(l, wanted) < covered(left, wanted)) left = l;
  }
  var top = wanted;
  if (covered(left, top) > 0) {
    // Nearest top that covers none, trying both ways from where it wanted to be.
    for (var d = 16.0; d <= box.height; d += 16) {
      final up = (wanted - d).clamp(edge, maxTop).toDouble(), down = (wanted + d).clamp(edge, maxTop).toDouble();
      if (covered(left, up) == 0) {
        top = up;
        break;
      }
      if (covered(left, down) == 0) {
        top = down;
        break;
      }
    }
  }
  if (covered(left, top) > 0) return (at: Offset(box.width - graphPanelWidth - edge, edge), docked: true);
  return (at: Offset(left, top), docked: false);
}

/// The cards of the seats on this page, in the overlay's coordinates (the clicked one left out by its rect).
List<Rect> _seatRects(BuildContext page, RenderBox? overlayBox, Rect here) {
  final out = <Rect>[];
  void visit(Element e) {
    if (e.widget is GraphSeatCard) {
      final ro = e.renderObject;
      if (ro is RenderBox && ro.attached && ro.hasSize) {
        final g = ro.localToGlobal(Offset.zero) & ro.size;
        final r = overlayBox != null && overlayBox.attached ? overlayBox.globalToLocal(g.topLeft) & g.size : g;
        if ((r.center - here.center).distance > 1) out.add(r);
      }
      return;
    }
    e.visitChildren(visit);
  }

  (page as Element).visitChildren(visit);
  return out;
}

/// Opens the panel for [seat], or moves it. With an [anchor] (the seat's rect on screen) on a wide window it floats beside the seat,
/// on the side with room, and a click outside shuts it; otherwise it is a bottom sheet. [onOpen] opens the whole agent.
void showGraphPanel(BuildContext context, {required String rigName, required Seat seat, Rect? anchor, required void Function(Seat) onOpen}) {
  final wide = MediaQuery.sizeOf(context).width >= 700;
  if (anchor == null || !wide) {
    closeGraphPanel();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(),
      // Lifts the sheet over the keyboard, so the pinned reply field stays in sight while typing; the sheet's height is
      // measured above the keyboard (the padding is outside it).
      builder: (context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: math.min(_roomOf(context) * 0.62, _roomOf(context) - MediaQuery.viewInsetsOf(context).bottom - 40)),
          child: GraphPanelBody(
          rigName: rigName,
          seat: seat,
          sheet: true,
          onOpen: (s) {
            Navigator.of(context).pop();
            onOpen(s);
          },
          onClose: () => Navigator.of(context).pop(),
          ),
        ),
      ),
    );
    return;
  }
  final overlay = Overlay.of(context);
  // Docked, it stays docked when another seat is clicked (the graph has made room: no seat is under it, and it does not jump).
  final stayDocked = graphPanelDock.value > 0;
  _entries.remove(overlay)?.remove(); // another seat moves it
  // The overlay may not start at the window's corner: the seat's rect in its own coordinates.
  final at = overlay.context.findRenderObject();
  final here = at is RenderBox && at.attached ? at.globalToLocal(anchor.topLeft) & anchor.size : anchor;
  final others = _seatRects(context, at is RenderBox ? at : null, here);
  // The graph area (what the page scrolls in, else the page): docked, the panel fills its height and never the header or the tabs.
  final areaBox = (Scrollable.maybeOf(context)?.context.findRenderObject() ?? context.findRenderObject());
  var area = Rect.largest;
  if (areaBox is RenderBox && areaBox.attached && areaBox.hasSize) {
    final g = areaBox.localToGlobal(Offset.zero) & areaBox.size;
    area = at is RenderBox && at.attached ? at.globalToLocal(g.topLeft) & g.size : g;
  }
  // The overlay sits above the page's inherited widgets: bring the theme and the app's scope along.
  final themes = InheritedTheme.capture(from: context, to: overlay.context);
  final store = AppScope.read(context);
  late final OverlayEntry entry;
  void close() {
    if (identical(_entries[overlay], entry)) {
      _entries.remove(overlay);
      entry.remove();
      graphPanelDock.value = 0;
    }
  }

  entry = OverlayEntry(
    builder: (context) => themes.wrap(AppScope(store: store, child: LayoutBuilder(builder: (context, box) {
      const gap = 14.0, edge = 8.0;
      final height = math.min(box.maxHeight - 2 * edge, 560.0);
      final placed = stayDocked
          ? (at: Offset(box.maxWidth - graphPanelWidth - edge, edge), docked: true)
          : placeGraphPanel(here: here, others: others, box: box.biggest, height: height, gap: gap, edge: edge);
      final docked = placed.docked;
      final dockRoom = docked ? graphPanelWidth + 2 * edge : 0.0;
      if (graphPanelDock.value != dockRoom && identical(_entries[overlay], entry)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (identical(_entries[overlay], entry)) graphPanelDock.value = dockRoom;
        });
      }
      final dockTop = math.max(edge, area.top.isFinite && area.top > -1e6 ? area.top : edge);
      final fullHeight = math.max(120.0, math.min(area.height.isFinite && area.height < 1e6 ? area.height : box.maxHeight, box.maxHeight - dockTop) - edge);
      final left = placed.at.dx, top = docked ? dockTop : placed.at.dy;
      final right = left > here.center.dx;
      final tip = (here.center.dy - top).clamp(24.0, height - 24).toDouble();
      return Stack(children: [
        // A click outside shuts it, and goes on to whatever it hit (another seat moves the panel).
        // A moment's wait: a click on a seat replaces the panel at once (it keeps a docked panel docked), a click on nothing shuts it.
        Positioned.fill(child: Listener(behavior: HitTestBehavior.translucent, onPointerDown: (_) => Timer(const Duration(milliseconds: 250), close))),
        Positioned(
          left: left,
          top: top,
          width: graphPanelWidth,
          child: Stack(clipBehavior: Clip.none, children: [
            // As high as its content, up to the room (a short terminal leaves no gap under it).
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: docked ? fullHeight : height),
              child: GraphPanelBody(
                rigName: rigName,
                seat: seat,
                onOpen: (s) {
                  close();
                  onOpen(s);
                },
                onClose: close,
              ),
            ),
            // The pointer toward the seat (none when docked).
            if (!docked)
              Positioned(
              left: right ? -6 : null,
              right: right ? null : -6,
              top: tip - 6,
              child: IgnorePointer(child: _Pointer(toLeft: right)),
            ),
          ]),
        ),
      ]);
    }))),
  );
  _entries[overlay] = entry;
  overlay.insert(entry);
}

/// The height the app has here: its navigator's (the window's, or what a test gives it).
double _roomOf(BuildContext context) {
  final nav = Navigator.of(context).context.findRenderObject();
  return nav is RenderBox && nav.hasSize ? nav.size.height : MediaQuery.sizeOf(context).height;
}

class _Pointer extends StatelessWidget {
  const _Pointer({required this.toLeft});
  final bool toLeft;
  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return Transform.rotate(
      angle: math.pi / 4,
      child: Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(
          color: k.surface,
          border: Border(
            left: toLeft ? BorderSide(color: k.border) : BorderSide.none,
            bottom: toLeft ? BorderSide(color: k.border) : BorderSide.none,
            right: toLeft ? BorderSide.none : BorderSide(color: k.border),
            top: toLeft ? BorderSide.none : BorderSide(color: k.border),
          ),
        ),
      ),
    );
  }
}

/// The panel's content: header (seat, state, Live, close), the request card when the seat needs you, the output (Chat or Terminal,
/// read only), and Open <seat>. [sheet]: on a phone, in a bottom sheet.
class GraphPanelBody extends StatefulWidget {
  const GraphPanelBody({super.key, required this.rigName, required this.seat, required this.onOpen, required this.onClose, this.sheet = false});
  final String rigName;
  final Seat seat;
  final bool sheet;
  final void Function(Seat) onOpen;
  final VoidCallback onClose;

  @override
  State<GraphPanelBody> createState() => _GraphPanelBodyState();
}

class _GraphPanelBodyState extends State<GraphPanelBody> {
  /// Open agents on's view, for this click; the switch in the panel changes it for this panel only.
  late AgentView _view = openAgentsOn.value;
  final _answered = AnsweredAsk(); // an answered ask's card is gone until the seat asks something else, as on Needs you
  bool _output = false; // on a phone a seat that needs you shows its output when asked
  PendingAsk? _pending;
  String? _pendingFor;
  HostFeed? _feed;

  @override
  void initState() {
    super.initState();
    // Esc always closes: this handler runs before any focused widget's (the chat's, a selection's).
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  bool _onKey(KeyEvent e) {
    if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.escape) return false;
    widget.onClose();
    return true;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final host = AppScope.read(context).active;
    final feed = host == null ? null : fleet.feedFor(host);
    if (!identical(feed, _feed)) {
      _feed?.removeListener(_onFeed);
      _feed = feed?..addListener(_onFeed);
    }
  }

  @override
  void dispose() {
    _feed?.removeListener(_onFeed);
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  void _onFeed() {
    if (mounted) setState(() {});
  }

  /// The seat as the feed has it now (the state and the ask move while the panel is open); the clicked one if it is gone.
  Seat get _seat {
    for (final r in _feed?.rigs ?? const <RigWithSeats>[]) {
      if (r.rig.name != widget.rigName) continue;
      for (final s in r.seats) {
        if (s.logicalId == widget.seat.logicalId) return s;
      }
    }
    return widget.seat;
  }

  void _readPending(Host host, Seat seat) {
    final sig = askSig(seat);
    if (_pendingFor == sig) return;
    _pendingFor = sig;
    PendingAsk.load(host, seat).then((p) {
      if (mounted && _pendingFor == sig) setState(() => _pending = p);
    });
  }

  /// The seat needs you and its card wasn't just answered.
  bool _asks(Seat seat) => (_feed?.waits.ownPrompt(seat) ?? seat.state == SeatState.needsYou) && !_answered.hides(seat);

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final host = AppScope.read(context).active;
    final seat = _seat;
    final status = statusOf(seat, host == null ? null : fleet.feedFor(host));
    final needs = host != null && _asks(seat);
    if (needs) _readPending(host, seat);
    // Open asks and updates from this seat are shown whole, above the output, and the panel scrolls (the output keeps its own height).
    final feed = host == null ? null : fleet.feedFor(host);
    if (host != null) SeatAsks.of(host, seat.sessionName ?? ''); // reads the seat's asks now, so the reply boxes below need no wait
    final hasFor = openAsksOf(feed, seat).isNotEmpty || openUpdatesOf(feed, seat).isNotEmpty;
    final roomy = needs || hasFor;
    final forYou = hasFor ? _ForYou(host: host!, seat: seat) : null;
    final views = agentViews(seat);
    final chatOk = views.chatWhy == null, termOk = views.terminalWhy == null;
    // The view in use: the one asked for if the seat has it, else the other.
    final view = _view == AgentView.chat ? (chatOk ? AgentView.chat : AgentView.terminal) : (termOk ? AgentView.terminal : AgentView.chat);
    // A terminal peek is as high as its text; a chat fills the panel.
    final fit = !widget.sheet && !roomy && view == AgentView.terminal;
    final showOutput = !roomy || !widget.sheet || _output;
    final output = SizedBox(
      height: widget.sheet ? 240 : (roomy ? 180 : null),
      child: view == AgentView.chat
          ? ChatPage(rigName: widget.rigName, seat: seat, embedded: true, readOnly: true, pickers: false)
          : _PeekTerminal(key: ValueKey('${seat.logicalId}-term'), rigName: widget.rigName, seat: seat),
    );
    final head = Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 4, 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 3), child: StatusShape(status, size: 16, semantics: false)),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(seat.logicalId, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: widget.sheet ? 20 : kText, fontWeight: FontWeight.w600, color: widget.sheet ? status.color(k) : k.ink)),
            if (widget.sheet && seatAgentLine(seat) != null) Text(seatAgentLine(seat)!, style: TextStyle(fontSize: kSmall, color: k.muted)),
            Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(status.label, style: TextStyle(fontSize: kSmall, color: status.color(k))),
              Text(' · ', style: TextStyle(fontSize: kSmall, color: k.muted)),
              Icon(Icons.circle, size: 7, color: k.added),
              Text(widget.sheet ? ' Live' : ' Live, read only', style: TextStyle(fontSize: kSmall, color: k.added)),
            ]),
          ]),
        ),
        // A sheet has its drag handle and a tap outside; the floating panel needs the X.
        if (!widget.sheet) IconButton(tooltip: 'Close', onPressed: widget.onClose, icon: const Icon(Icons.close, size: 20)),
      ]),
    );
    // The app's small segmented switch (as Details | Tiles in a team's header), on the card's left edge.
    final switcher = Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: _PanelSwitch(view: view, chat: chatOk, terminal: termOk, onChanged: (v) => setState(() => _view = v)),
      ),
    );
    final foot = Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
      child: Row(children: [
        if (!widget.sheet) Expanded(child: Text('Esc closes', style: TextStyle(fontSize: kSmall, color: k.muted))) else const Spacer(),
        widget.sheet
            ? Expanded(child: OutlinedButton(onPressed: () => widget.onOpen(seat), style: compactAction, child: Text('Open ${seat.logicalId}')))
            : OutlinedButton(onPressed: () => widget.onOpen(seat), style: compactAction, child: Text('Open ${seat.logicalId}')),
      ]),
    );
    final body = widget.sheet
        ? Flexible(
            child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                if (needs)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: NeedsYouCard(
                      key: ValueKey('ask-${askSig(seat)}'),
                      host: host,
                      seat: seat,
                      where: [host.name, widget.rigName].join(', '),
                      age: seat.waitingSince,
                      pending: _pending,
                      onOpen: () => widget.onOpen(seat),
                      onAnswered: () => setState(() => _answered.mark(seat)),
                    ),
                  ),
                if (forYou != null) forYou,
                if (roomy)
                  RowTile(
                    minHeight: 56,
                    title: 'Output: Chat, Terminal',
                    trailing: Icon(_output ? Icons.expand_less : Icons.chevron_right),
                    onTap: () => setState(() => _output = !_output),
                  ),
                if (!roomy || _output) ...[switcher, output],
              ]),
            ),
          )
        : roomy
        ? Expanded(
            child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (needs)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: NeedsYouCard(
                    key: ValueKey('ask-${askSig(seat)}'),
                    host: host,
                    seat: seat,
                    where: [host.name, widget.rigName].join(', '),
                    age: seat.waitingSince,
                    pending: _pending,
                    onOpen: () => widget.onOpen(seat),
                    onAnswered: () => setState(() => _answered.mark(seat)),
                  ),
                ),
                if (forYou != null) forYou,
                if (widget.sheet)
                  RowTile(
                    minHeight: 56,
                    title: 'Output: Chat, Terminal',
                    trailing: Icon(_output ? Icons.expand_less : Icons.chevron_right),
                    onTap: () => setState(() => _output = !_output),
                  )
                else
                  switcher,
                if (showOutput) ...[if (widget.sheet) switcher, output],
              ]),
            ),
          )
        : fit
            ? Flexible(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [switcher, Flexible(child: output)]))
            : Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [switcher, Expanded(child: output)]));
    return Material(
          color: k.surface,
          elevation: widget.sheet ? 0 : 12,
          shape: widget.sheet ? null : RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius), side: BorderSide(color: k.border)),
          clipBehavior: Clip.antiAlias,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: widget.sheet || fit ? MainAxisSize.min : MainAxisSize.max, children: [head, body, if (hasFor) _ForYouReply(host: host!, seat: seat), foot]),
    );
  }
}

/// The agent's screen, read only: its tmux pane's text, read again every 2 s while the panel is open. It does not attach or
/// resize anything (a tile's terminal resizes the agent's window to itself; a peek must not rewrap someone else's session).
/// Costs one short read over SSH every 2 s while open; colours are not kept.
class _PeekTerminal extends StatefulWidget {
  const _PeekTerminal({super.key, required this.rigName, required this.seat});
  final String rigName;
  final Seat seat;
  @override
  State<_PeekTerminal> createState() => _PeekTerminalState();
}

class _PeekTerminalState extends State<_PeekTerminal> {
  Timer? _timer;
  String? _text;
  bool _read = false, _reading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _load();
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => _load());
    });
  }

  Future<void> _load() async {
    final host = AppScope.read(context).active;
    if (host == null || _reading) return;
    _reading = true;
    try {
      final out = await readPane(host, widget.seat);
      if (!mounted) return;
      // Trailing blanks go: the pane is as tall as the window, mostly empty under a short screen.
      final lines = [for (final l in (out ?? '').split('\n')) l.trimRight()];
      while (lines.isNotEmpty && lines.last.isEmpty) {
        lines.removeLast();
      }
      final text = lines.join('\n');
      if (!_read || text != _text) setState(() => _text = text.isEmpty ? null : text);
      _read = true;
    } catch (_) {
      if (mounted) setState(() => _read = true);
    } finally {
      _reading = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    if (!_read) return const SizedBox.shrink();
    if (_text == null) {
      return Center(child: Padding(padding: const EdgeInsets.all(16), child: Text('Nothing on its screen yet.', style: TextStyle(fontSize: kSmall, color: k.muted))));
    }
    // A dark block in both themes (a terminal is dark; 4.5:1 and better in light too), as high as its text up to the room, the newest
    // lines at its foot.
    return Align(
      alignment: Alignment.topCenter,
      heightFactor: 1,
      child: Container(
        margin: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        decoration: BoxDecoration(color: const Color(0xFF111111), borderRadius: BorderRadius.circular(8)),
        child: SingleChildScrollView(
          reverse: true,
          padding: const EdgeInsets.all(10),
          child: SelectableText(_text!, style: mono(context, size: 11, color: const Color(0xFFE6E6E6))),
        ),
      ),
    );
  }
}

/// Chat | Terminal as the app draws its small segmented switches (RigViewSwitch): 28 tall on the fill, the chosen segment on the
/// control with a hairline; a view the seat does not have is dimmed and does nothing.
class _PanelSwitch extends StatelessWidget {
  const _PanelSwitch({required this.view, required this.chat, required this.terminal, required this.onChanged});
  final AgentView view;
  final bool chat, terminal;
  final ValueChanged<AgentView> onChanged;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    Widget segment(AgentView v, String label, bool enabled) {
      final on = view == v;
      return Semantics(
        button: true,
        selected: on,
        enabled: enabled,
        inMutuallyExclusiveGroup: true,
        label: label,
        excludeSemantics: true,
        onTap: enabled ? () => onChanged(v) : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled ? () => onChanged(v) : null,
          child: MouseRegion(
            cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.forbidden,
            child: Container(
              height: 22,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: on ? k.control : Colors.transparent,
                borderRadius: BorderRadius.circular(kRadius - 1),
                border: on ? Border.all(color: k.border) : null,
              ),
              child: Center(
                widthFactor: 1,
                child: Text(label,
                    style: TextStyle(
                        fontSize: kText,
                        fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                        color: on ? k.ink : (enabled ? k.muted : k.muted.withValues(alpha: 0.5)))),
              ),
            ),
          ),
        ),
      );
    }

    return Semantics(
      label: 'Output view',
      container: true,
      child: Container(
        height: 28,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: k.fill, borderRadius: BorderRadius.circular(kRadius)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          segment(AgentView.chat, 'Chat', chat),
          const SizedBox(width: 2),
          segment(AgentView.terminal, 'Terminal', terminal),
        ]),
      ),
    );
  }
}

/// What the seat sent you that is still open (its asks and updates), each in full: the same card as the Questions tab (the
/// summary, the whole text, the reply box). It sits in the panel's scroll, with no height cap. With one item its reply box is
/// pinned under the scroll ([_ForYouReply]), so it stays in reach however long the text is.
List<AttentionItem> _forYouOf(HostFeed feed, Seat seat) => [...openAsksOf(feed, seat), ...openUpdatesOf(feed, seat)];

class _ForYou extends StatelessWidget {
  const _ForYou({required this.host, required this.seat});
  final Host host;
  final Seat seat;

  @override
  Widget build(BuildContext context) {
    final feed = fleet.feedFor(host);
    return ListenableBuilder(
      listenable: Listenable.merge([feed, SeatAsks.of(host, seat.sessionName ?? '')]),
      builder: (context, _) {
        final items = _forYouOf(feed, seat);
        if (items.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final i in items)
              UpdateCard(
                key: ValueKey('for-you|${i.id}'),
                feed: feed,
                item: i,
                heading: isMissedDuty(i) ? 'Missed scheduled call' : isNotice(i) ? 'Notice' : isUpdateItem(i) ? 'Update' : 'For you',
                bordered: false,
                box: items.length > 1 && (i.requestId == null || !permissionAsk(host, seat, i.requestId!)),
                onSent: () {},
              ),
          ]),
        );
      },
    );
  }
}

/// The reply box of the one open item, pinned between the panel's scroll and its foot.
class _ForYouReply extends StatelessWidget {
  const _ForYouReply({required this.host, required this.seat});
  final Host host;
  final Seat seat;

  @override
  Widget build(BuildContext context) {
    final feed = fleet.feedFor(host);
    final k = Tokens.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([feed, SeatAsks.of(host, seat.sessionName ?? '')]),
      builder: (context, _) {
        final items = _forYouOf(feed, seat);
        if (items.length != 1) return const SizedBox.shrink();
        final i = items.single;
        if (i.requestId != null && permissionAsk(host, seat, i.requestId!)) return const SizedBox.shrink();
        final box = personReplyBoxOn(feed, feed.api, i);
        if (box == null) return const SizedBox.shrink();
        return DecoratedBox(
          decoration: BoxDecoration(border: Border(top: BorderSide(color: k.border))),
          child: Padding(padding: const EdgeInsets.fromLTRB(14, 8, 14, 0), child: box),
        );
      },
    );
  }
}
