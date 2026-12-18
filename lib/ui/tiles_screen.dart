import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:xterm/xterm.dart';
import 'terminal_style.dart';

import '../data/fleet.dart';
import '../data/host_store.dart' show isDesktop;
import '../data/seat_poll.dart';
import '../main.dart';
import '../models.dart';
import '../terminal/copy_text.dart';
import '../terminal/terminal_link.dart';
import '../terminal/tmux_scroll.dart';
import '../terminal/links.dart';
import '../terminal/transport.dart';
import 'kit.dart' show FitSpans;
import 'action_rows.dart' show showActionRows;
import 'rig/seat_actions.dart' show seatMenuRows;
import 'rig/seat_sheet.dart' show showSeatSheet;
import 'agent_panels.dart' show AgentInfoButton, AgentMediaCounts, DockTab, PanelPreviewHost, openDockTab, seatMedia;
import '../data/chat_cache.dart' show RigMedia;
import '../data/plugins.dart' show PluginScreen, pluginStore;
import 'common.dart' show toast;
import 'file_drop.dart';
import 'agent_header.dart' show AgentHeader;
import 'agent_view_switch.dart' show AgentView, AgentViews, agentViews;
import 'chat_screen.dart' show ChatPage, seatScreen;
import 'tile_views.dart';
import 'desktop_shell.dart' show seatPanelKey, showsInPanel;
import 'rig/rig_bar.dart' show RigBar;
import 'rig/rig_tab_strip.dart' show rigTabRowFrame, rigTabStrip;
import 'rig/rig_host.dart' show RigHost, RigHostState, RigMode;
import 'rig_screen.dart' show RigScreen;
import 'usage_strip.dart' show contextColor, contextWeight;
import 'main_agent.dart' show MainMarkOfSeat;
import 'status_shape.dart';
import 'terminal_screen.dart' show shiftEnterNewline;
import 'theme.dart';

/// Opens the tiles in the content panel (the whole window on a narrow desktop).
/// A rig's first screen: its details (the tiles with [tiles], which the Mac sidebar's row asks for), on desktop a running rig's in its host (Details | Tiles), the tiles with [enlarge]'s
/// agent enlarged when one is asked for; on the phone its details (never the tiles), with [enlarge]'s agent opened over them
/// as chat (a Claude agent) or terminal.
Widget rigHome(RigWithSeats r, String projectName, {String? enlarge, Key? key, bool tiles = false}) {
  if (r.rig.status != 'stopped' && isDesktop) {
    return RigHost(
        key: key, rig: r.rig, seats: r.seats, projectName: projectName, enlarge: enlarge, initial: enlarge != null || tiles ? RigMode.tiles : RigMode.rig);
  }
  final seat = r.seats.where((s) => TilesScreen.tiled(s) && s.logicalId == enlarge).firstOrNull;
  return seat == null || r.rig.status == 'stopped' ? RigScreen(rig: r.rig, projectName: projectName) : seatScreen(r.rig.name, seat);
}

/// Asks the tiles of rig `rigId` on top of the content panel to enlarge `seat`. Tiles that take it set it back to
/// null; a request still set after [tilesEnlarge] returns found no such tiles.
final enlargeRequest = ValueNotifier<({String rigId, String seat})?>(null);

/// Enlarges [seat] in its rig's tiles when they are on top of the content panel; false when they aren't.
bool tilesEnlarge(String rigId, String seat) {
  enlargeRequest.value = (rigId: rigId, seat: seat);
  final taken = enlargeRequest.value == null;
  enlargeRequest.value = null;
  return taken;
}

/// An agent's terminal from a chat on the Mac: when the rig's tiles are alive (its host is on a route under this chat) the tile
/// enlarges and this chat goes, so the agent keeps its one client; false when there are no such tiles (open a terminal screen).
bool terminalInTile(BuildContext context, Seat seat) {
  final host = RigHostState.liveFor(seat.rigId);
  if (!isDesktop || !TilesScreen.tiled(seat) || host == null) return false;
  // Back to the host, past anything between it and this chat (Agent details...).
  final route = host.route;
  Navigator.of(context).popUntil((r) => r == route || r.isFirst);
  // After the chat has left, the tiles' route is the current one and takes the request.
  WidgetsBinding.instance.addPostFrameCallback((_) => tilesEnlarge(seat.rigId, seat.logicalId));
  return true;
}

/// Every running agent of a rig as a live terminal in one grid (desktop). Each tile reflows, resizing its agent's window
/// to the tile; a double click enlarges one, and another shrinks it back. [enlarge] opens with that seat enlarged.
class TilesScreen extends StatefulWidget {
  const TilesScreen({super.key, required this.rig, required this.seats, required this.projectName, this.enlarge});
  final Rig rig;
  final String projectName;
  final List<Seat> seats;
  final String? enlarge;

  /// The seats with a tile: running agents with a session.
  static bool tiled(Seat s) => s.isAgent && s.sessionName != null && s.state != SeatState.stopped;
  @override
  State<TilesScreen> createState() => _TilesScreenState();
}

class _TilesScreenState extends State<TilesScreen> with SingleTickerProviderStateMixin {
  late List<Seat> _seats = widget.seats.where(TilesScreen.tiled).toList();
  Timer? _poll;
  late String? _enlarged = widget.enlarge, _focused = widget.enlarge;

  /// Enlarging grows the tile out of its grid cell and shrinking puts it back, over the others as they fade: the
  /// layout jumps to its end at once (the agent's window resizes once) and a transform carries the tile there.
  late final _flip = AnimationController(vsync: this, duration: kMotion, value: 1)
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed && mounted) setState(() => _moving = null);
    });
  late final _eased = _flip.drive(CurveTween(curve: kEaseOut));
  String? _moving;
  bool _growing = false;

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(seatPollEvery, (_) => _refresh());
    enlargeRequest.addListener(_onEnlargeRequest);
    tileViews.addListener(_onTileViews);
  }

  void _onEnlargeRequest() {
    final r = enlargeRequest.value;
    if (r == null || r.rigId != widget.rig.id || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
    enlargeRequest.value = null;
    _enlarge(r.seat);
  }

  void _enlarge(String? seat) {
    final from = _enlarged;
    if (seat == from) return;
    setState(() {
      _focused = seat ?? from;
      _enlarged = seat;
      // One agent enlarged in place of another just swaps.
      _moving = from == null || seat == null ? seat ?? from : null;
      _growing = seat != null;
    });
    if (_moving == null || MediaQuery.disableAnimationsOf(context)) {
      _flip.value = 1;
      _moving = null;
    } else {
      _flip.forward(from: 0);
    }
  }

  /// The ground around an enlarged tile follows its view.
  void _onTileViews() => setState(() {});

  @override
  void dispose() {
    enlargeRequest.removeListener(_onEnlargeRequest);
    tileViews.removeListener(_onTileViews);
    _flip.dispose();
    _poll?.cancel();
    super.dispose();
  }

  /// Behind the rig page (a host keeps the tiles alive, tickers off) the poll waits; coming back refreshes at once.
  bool _shown = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shown = TickerMode.valuesOf(context).enabled;
    final back = shown && !_shown;
    _shown = shown;
    if (back) _refresh();
  }

  Future<void> _refresh() async {
    if (!mounted || !_shown) return;
    final api = AppScope.clientOf(context);
    if (api == null) return;
    try {
      final all = await api.seats(widget.rig.id);
      if (mounted) {
        if (AppScope.read(context).active case final host?) fleet.feedFor(host).applyShells(all);
      }
      final seats = all.where(TilesScreen.tiled).toList();
      if (mounted) setState(() => _seats = seats);
    } catch (_) {/* keep the last known seats */}
  }

  /// Each tile's state, so the agent row over an enlarged one can open the tile's own ⋯ list.
  final _tileKeys = <String, GlobalKey<_TileState>>{};

  /// The enlarged tile's agent row (a chat's only header; the tile has none then): a double click on it shrinks the tile back, as
  /// on the bar of a small one. Its body stays the chat's, where a double click selects a word.
  Duration? _rowDown;

  void _rowPointer(PointerDownEvent e, Seat s) {
    if (e.kind == PointerDeviceKind.mouse && e.buttons == kSecondaryMouseButton) return;
    final double = _rowDown != null && e.timeStamp - _rowDown! < const Duration(milliseconds: 300);
    _rowDown = double ? null : e.timeStamp;
    if (double) _toggle(s);
  }

  void _toggle(Seat s) {
    if (_seats.length == 1) return;
    _enlarge(_enlarged == s.logicalId ? null : s.logicalId);
  }

  /// A Claude agent's tile shows its terminal or its chat, per agent (the choice sticks); every other agent shows its terminal.
  AgentView _viewOf(Seat s) {
    final host = AppScope.read(context).active;
    if (host == null || !s.isClaude || agentViews(s).chatWhy != null) return AgentView.terminal;
    return tileViewOf(host.id, widget.rig.name, s.logicalId);
  }

  void _setView(Seat s, AgentView v) {
    final host = AppScope.read(context).active;
    if (host != null) setTileView(host.id, widget.rig.name, s.logicalId, v);
  }

  Widget _agentRow(BuildContext context, Seat s) {
    final cwd = s.cwd;
    return AgentHeader(
      seat: s,
      title: s.logicalId,
      subtitle: FitSpans([
        [TextSpan(text: dotJoin([cwd == null ? widget.rig.name : '${widget.projectName} › ${widget.rig.name}', seatAgentLine(s)]))],
        [TextSpan(text: cwd == null ? widget.rig.name : '${widget.projectName} › ${widget.rig.name}')],
      ], style: mono(context)),
      menuTooltip: 'Actions for ${s.logicalId}',
      onMenu: () => _tileKeys[s.logicalId]?.currentState?._menu(),
      // The tile's own view, switched in place: the chat and the terminal share the enlarged tile.
      showing: _viewOf(s),
      views: agentViews(s),
      onSwitch: () => _setView(s, _viewOf(s) == AgentView.chat ? AgentView.terminal : AgentView.chat),
      extraActions: const [AgentInfoButton()],
      showBack: false,
      // With one agent there is no grid to shrink back to.
      onShrink: _seats.length > 1 ? () => _enlarge(null) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    // One agent: its tile is the enlarged view (the full header, the dock), not a grid of one.
    final enlarged = _seats.length == 1 ? 0 : _seats.indexWhere((s) => s.logicalId == _enlarged);
    // The sidebar marks the enlarged agent, else the rig.
    // Only while the tiles are the screen on show: behind the rig page (a host keeps them alive) they leave the sidebar alone.
    if (_shown) showsInPanel(context, enlarged >= 0 ? seatPanelKey(_seats[enlarged]) : 'rig:${widget.rig.id}');
    final n = _seats.length;
    final cols = n == 0 ? 1 : math.sqrt(n).ceil();
    final rows = n == 0 ? 1 : (n / cols).ceil();
    Widget tile(Seat s, {required bool big}) => _Tile(
          key: _tileKeys.putIfAbsent(s.logicalId, () => GlobalKey<_TileState>()),
          rigName: widget.rig.name,
          seat: s,
          big: big,
          focused: _focused == s.logicalId,
          visible: big || enlarged < 0,
          onFocus: () => setState(() => _focused = s.logicalId),
          onToggle: () => _toggle(s),
        );
    return Scaffold(
      // Dark around terminals; an enlarged chat sits on the page's ground.
      backgroundColor: enlarged >= 0 && _viewOf(_seats[enlarged]) == AgentView.chat ? k.ground : k.termBg,
      body: Column(children: [
        // The rig's fixed row, the one the page and the chat have; Rig details opens the page in this screen's place.
        RigBar(rig: widget.rig, seats: _seats, projectName: widget.projectName, showBack: true, view: RigMode.tiles),
        // The page's row of tabs, in the same place as under its bar, with none selected: a tab opens the page on it.
        ValueListenableBuilder<int>(
            valueListenable: RigHost.maybeOf(context)?.workOpen ?? ValueNotifier(0),
            builder: (context, open, _) =>
                rigTabRowFrame(context, rigTabStrip(context, rig: widget.rig, open: open, selected: '', onChanged: (id) => RigHost.maybeOf(context)?.showTab(id)))),
        // An enlarged tile is the agent's full terminal: its row (name at the left; Chat | Terminal, the panels toggle and ⋯ at the
        // right) under the rig's, with the dock beside the terminal.
        if (enlarged >= 0)
          ValueListenableBuilder<Map<String, AgentView>>(
              valueListenable: tileViews,
              builder: (context, _, __) => Listener(onPointerDown: (e) => _rowPointer(e, _seats[enlarged]), child: _agentRow(context, _seats[enlarged]))),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(4),
            // One flat list keyed by seat: a tile keeps its connection when the grid changes shape, and enlarging only
            // resizes it, so each agent has one client and its window follows the tile. The others stay connected, hidden.
            child: LayoutBuilder(
              builder: (context, box) {
                Rect cell(int i) => Rect.fromLTWH(i % cols * box.maxWidth / cols, i ~/ cols * box.maxHeight / rows,
                    box.maxWidth / cols, box.maxHeight / rows);
                final full = Offset.zero & box.biggest;
                final moving = _seats.indexWhere((s) => s.logicalId == _moving);
                Widget place(int i) {
                  final to = i == enlarged ? full : cell(i);
                  final from = _growing ? cell(i) : full;
                  // The same wrappers every frame, moving or not: a changed tree would reconnect the tile.
                  final child = FadeTransition(
                    // The rest fade out under the growing tile, back in under the shrinking one.
                    opacity: moving < 0 || i == moving
                        ? kAlwaysCompleteAnimation
                        : _growing
                            ? ReverseAnimation(_eased)
                            : _eased,
                    child: AnimatedBuilder(
                      animation: _eased,
                      child: Padding(padding: const EdgeInsets.all(3), child: tile(_seats[i], big: i == enlarged)),
                      builder: (_, child) {
                        final r = i == moving ? Rect.lerp(from, to, _eased.value)! : to;
                        return Transform(
                          transform: Matrix4.translationValues(r.left - to.left, r.top - to.top, 0)
                              .multiplied(Matrix4.diagonal3Values(r.width / to.width, r.height / to.height, 1)),
                          child: child,
                        );
                      },
                    ),
                  );
                  return Positioned.fromRect(
                    key: ValueKey(_seats[i].logicalId),
                    rect: to,
                    child: Offstage(offstage: enlarged >= 0 && i != enlarged && moving < 0, child: child),
                  );
                }

                // The moving tile paints over the others.
                return Stack(children: [
                  for (var i = 0; i < n; i++)
                    if (i != moving) place(i),
                  if (moving >= 0) place(moving),
                ]);
              },
            ),
          ),
        ),
      ]),
    );
  }
}

class _Tile extends StatefulWidget {
  const _Tile(
      {super.key,
      required this.rigName,
      required this.seat,
      required this.big,
      required this.focused,
      required this.visible,
      required this.onFocus,
      required this.onToggle});
  final String rigName;
  final Seat seat;
  final bool big;
  final bool focused;

  /// On screen: false for the grid's tiles while one is enlarged.
  final bool visible;
  final VoidCallback onFocus;
  final VoidCallback onToggle;
  @override
  State<_Tile> createState() => _TileState();
}

/// The grid tile's bar: 28 high.
const _barHeight = 36.0;

class _TileState extends State<_Tile> {
  final _terminal = Terminal(maxLines: 5000);
  final _selection = TerminalController();
  final _focus = FocusNode();
  TerminalTransport? _transport;
  TerminalLink? _link;
  String? _error;
  Duration? _lastDown;
  Stream<List<RigMedia>>? _media;

  /// The image and file counts, and whether the bar has room for them (when not, the ⋯ lists them): what [_menu] reads.
  ({int images, int files, int artifacts}) _counts = (images: 0, files: 0, artifacts: 0);
  DockTab? _artifactsTab;
  bool _countsShown = true;

  late final _scroll = TmuxScroller(
      session: widget.seat.sessionName,
      host: () => AppScope.read(context).active,
      onError: (m) {
        if (mounted) toast(context, m);
      });

  void _input(String data) => switch (_transport) {
        final t? => _scroll.send(t.sendRaw, data),
        null => null,
      };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _connect();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _media ??= seatMedia(context, widget.seat);
  }

  /// Enlarges the tile and opens the dock on [tab], as Info does.
  void _openTab(DockTab tab) {
    widget.onToggle();
    openDockTab(tab);
  }

  @override
  void didUpdateWidget(_Tile old) {
    super.didUpdateWidget(old);
    // Back from the enlarged view: the typing goes to the tile it came from.
    // Not on a chat tile: its terminal is hidden, and typing meant for the chat must not reach the agent unseen.
    if (widget.visible && widget.focused && (widget.big != old.big || !old.visible)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_chat) _focus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    _link?.close();
    _selection.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    final host = AppScope.read(context).active;
    if (host == null) return;
    setState(() => _error = null);
    try {
      // A tile reflows: it resizes its agent's window to the tile, as the single desktop terminal does (the one shared connect).
      final link = await connectTerminal(host, SeatTarget(widget.rigName, widget.seat), _terminal,
          onInput: _input, alive: () => mounted, onError: (m) => setState(() => _error = m));
      if (link == null) return;
      _link = link;
      setState(() => _transport = link.transport);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  /// The agent's ⋯ list, the one its header has: Open as chat / terminal (the tile enlarges), Agent details, Reconnect...
  void _menu() {
    final seat = widget.seat;
    final reconnect = (Icons.refresh_outlined, 'Reconnect', null, _reconnect);
    final rows = seatMenuRows(context, widget.rigName, seat,
        onTerminal: widget.onToggle,
        extra: [reconnect],
        onDetails: () => showSeatSheet(context, widget.rigName, seat,
            onTerminal: widget.onToggle, extraActions: [(reconnect.$1, reconnect.$2, _reconnect)]));
    showActionRows(context, seat.logicalId, (
      items: [
        // The counts and the context bar are not in the tile's bar any more: Info enlarges the tile and opens the dock with them.
        if (!widget.big) (Icons.open_in_full, 'Enlarge', null, widget.onToggle),
        if (!widget.big)
          (
            Icons.info_outline,
            'Info',
            null,
            () => _openTab(DockTab.info)
          ),
        // Counts the bar had no room for.
        if (!widget.big && !_countsShown && _counts.images > 0)
          (Icons.photo_library_outlined, 'Images ${_counts.images}', null, () => _openTab(DockTab.images)),
        if (!widget.big && !_countsShown && _counts.files > 0)
          (Icons.edit_note, 'Files changed ${_counts.files}', null, () => _openTab(DockTab.files)),
        if (!widget.big && !_countsShown && _counts.artifacts > 0 && _artifactsTab != null)
          (Icons.web_asset_outlined, 'Artifacts ${_counts.artifacts}', null, () => _openTab(_artifactsTab!)),
        ...rows.items,
      ],
      danger: rows.danger,
    ));
  }

  /// This tile shows its chat (a Claude agent whose tile was switched to Chat).
  bool get _chat {
    final host = AppScope.read(context).active;
    final s = widget.seat;
    return host != null && s.isClaude && agentViews(s).chatWhy == null && tileViewOf(host.id, widget.rigName, s.logicalId) == AgentView.chat;
  }

  void _setView(AgentView v) {
    final host = AppScope.read(context).active;
    if (host != null) setTileView(host.id, widget.rigName, widget.seat.logicalId, v);
  }

  Future<void> _reconnect() async {
    await _link?.close();
    _link = null;
    if (mounted) setState(() => _transport = null);
    await _connect();
  }

  /// A second press within 300 ms is a double click; a Listener sees it without taking the terminal's own taps. A
  /// right click does nothing (the ⋯ is the menu, and the terminal does not send it to tmux either).
  void _down(PointerDownEvent e) {
    if (e.kind == PointerDeviceKind.mouse && e.buttons == kSecondaryMouseButton) return;
    widget.onFocus();
    // A chat body is never a double-click target (it selects a word there): only the bar counts on a chat tile, and it keeps the chat's
    // own focus.
    if (_chat && (widget.big || e.localPosition.dy > _barHeight)) return;
    if (!_chat) _focus.requestFocus();
    // The pointer's own timestamp, not the wall clock: a loaded machine can't stretch two quick presses apart.
    final now = e.timeStamp;
    final double = _lastDown != null && now - _lastDown! < const Duration(milliseconds: 300);
    _lastDown = double ? null : now;
    if (double) widget.onToggle();
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    // The dock sits outside the tile's Listener: clicks in it don't count toward a double click.
    return PanelPreviewHost(seat: widget.big ? widget.seat : null, focus: _focus, child: Listener(
      onPointerDown: _down,
      child: DecoratedBox(
        decoration: BoxDecoration(color: Status.of(widget.seat.state).termBg(k)),
        // The border is drawn over the content (a chat tile's ground would hide it otherwise: the terminal is transparent, the chat is
        // not), square corners: the rough terminal look.
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: Border.all(
                color: Status.of(widget.seat.state).edge(k) ?? (widget.focused ? k.ink : k.border), width: widget.focused ? 2 : 1),
          ),
        child: ClipRect(
          child: Column(children: [
            if (!widget.big) _bar(context),
            Expanded(
              child: ValueListenableBuilder<Map<String, AgentView>>(
                valueListenable: tileViews,
                builder: (context, _, __) {
                  final chat = _chat;
                  // The hidden terminal gives up the keyboard: it is only Offstage, which does not exclude focus, so a key meant for the
                  // chat would reach the agent (it could answer a permission prompt unseen).
                  if (chat && _focus.hasFocus) WidgetsBinding.instance.addPostFrameCallback((_) => _focus.unfocus());
                  // The terminal stays connected under the chat (one client per agent), so switching back is instant.
                  return Stack(children: [
                    // Hidden, the terminal takes no keys (ExcludeFocus) and no file drops (its drop target is enabled by TickerMode, which
                    // Offstage leaves on: a file dropped on a chat tile would be pasted into the agent's input unseen).
                    Positioned.fill(child: TickerMode(enabled: !chat, child: ExcludeFocus(excluding: chat, child: Offstage(offstage: chat, child: _terminalBody(context))))),
                    if (chat)
                      // The page ground, not the terminal's dark one: the chat's ink text is the theme's (light ink on 22,22,22 was 1.4:1).
                      // The state colour stays on the tile's border.
                      Positioned.fill(
                        child: ColoredBox(
                          color: Tokens.of(context).ground,
                          child: ChatPage(
                          key: ValueKey('tile-chat-${widget.seat.logicalId}'),
                          rigName: widget.rigName,
                          seat: widget.seat,
                          embedded: true,
                          // Small tiles are the reply box alone; the pickers come when the tile is enlarged.
                          pickers: widget.big,
                        ),
                        ),
                      ),
                  ]);
                },
              ),
            ),
          ]),
        ),
        ),
      ),
      ));
  }

  /// The grid tile's bar (option B): the mark, the name, the rig, the context %, the Terminal | Chat toggle (Claude agents), ⋯; a 2 px
  /// line along its bottom edge is the context. 36 high (4 px above and below the 28 px row), ground, a hairline under it.
  Widget _bar(BuildContext context) {
    final k = Tokens.of(context);
    final seat = widget.seat;
    final state = Status.of(seat.state);
    final pct = seat.contextUsedPercent;
    final claude = seat.isClaude;
    final views = agentViews(seat);
    final host = AppScope.read(context).active;
    return ListenableBuilder(listenable: pluginStore, builder: (context, _) => StreamBuilder<List<RigMedia>>(stream: _media, builder: (context, snap) => LayoutBuilder(builder: (context, box) {
    // A narrow tile (3 columns in a small window is about 175 px) drops parts, never the ⋯ (it is the way to Enlarge): the name keeps
    // 50 px and ellipsizes first, then the image and file counts go (the ⋯ lists them), then the %, then the toggle (it is in the ⋯ as
    // Open as chat / terminal). Widths: padding 14, mark and gap 24, name gap 8, ⋯ and its gap 32, toggle and its gap 58, % and its
    // gap 36, the counts [AgentMediaCounts.widthOf].
    // The artifacts count only where the host has the artifacts plugin's tab, which a tap opens.
    final artifactsTab = _artifactsTab = host == null
        ? null
        : [for (final t in pluginStore.tabsFor(host, PluginScreen.agent)) if (t.plugin.id == 'artifacts') DockTab.plugin(t.key)].firstOrNull;
    final counts = _counts = AgentMediaCounts.countsOf(snap.data ?? const []);
    final countsWidth = AgentMediaCounts.widthOf(counts.images, counts.files, artifactsTab == null ? 0 : counts.artifacts);
    var room = box.maxWidth - 14 - 24 - 8 - 32 - 50;
    final showToggle = claude && room >= 58;
    if (showToggle) room -= 58;
    final showPct = pct != null && room >= 36;
    if (showPct) room -= 36;
    final showCounts = _countsShown = room >= countsWidth;
    final nameRoom = (box.maxWidth - 14 - 24 - 8 - 32 - (showToggle ? 58 : 0) - (showPct ? 36 : 0) - (showCounts ? countsWidth : 0))
        .clamp(0.0, double.infinity);
    return Container(
      height: _barHeight,
      decoration: BoxDecoration(color: k.ground, border: Border(bottom: BorderSide(color: k.border))),
      child: Stack(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
          child: Row(children: [
            // The runtime's logo in the state colour: the mark every agent row has.
            SizedBox.square(dimension: 16, child: FittedBox(child: StatusIcon.agent(runtime: seat.runtime, compact: true))),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: nameRoom),
              child: Text(seat.logicalId,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: state == Status.needsYou ? k.wait : k.ink)),
            ),
            MainMarkOfSeat(seat),
            const SizedBox(width: 6),
            StatusShape(state, size: 12),
            const SizedBox(width: 8),
            // The free space is the rig's (and the error's or the limit's words, at the right of it): one Expanded. A Spacer beside a
            // Flexible split the space in two and left the rig's unused half as a gap before the right group.
            Expanded(
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Flexible(
                  child: FitSpans([
                    [TextSpan(text: seatAgentLine(seat) == null ? widget.rigName : '${widget.rigName}  ·  ${seatAgentLine(seat)}')],
                    [TextSpan(text: widget.rigName)],
                  ], style: mono(context, size: kSmall, color: k.muted)),
                ),
                if (_error != null) Flexible(child: Text(_error!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kSmall, color: k.muted))),
                // At its usage limit (OpenRig 0.7.22+): the words, in muted red.
                if (usageLimitLine(seat) case final limit?)
                  Flexible(child: Text(limit, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kSmall, color: limitColor(k)))),
              ]),
            ),
            // The images and files the agent touched, each opening its dock tab; nothing at zero.
            if (showCounts)
              AgentMediaCounts(
                  images: counts.images, files: counts.files, artifacts: counts.artifacts, artifactsTab: artifactsTab, onOpen: _openTab),
            // Unknown: nothing (no 0%).
            if (showPct) ...[
              const SizedBox(width: 8),
              Text('${pct.round()}%', style: mono(context, size: kSmall, color: contextColor(pct, k)).copyWith(fontWeight: contextWeight(pct))),
            ],
            if (showToggle) ...[
              const SizedBox(width: 8),
              ValueListenableBuilder<Map<String, AgentView>>(
                valueListenable: tileViews,
                builder: (context, _, __) => _ViewToggle(view: _chat ? AgentView.chat : AgentView.terminal, views: views, onChanged: _setView),
              ),
            ],
            const SizedBox(width: 8),
            // The agent's actions, the list its header's ⋯ opens: the way in (a right click does nothing).
            IconButton(
              tooltip: 'Actions for ${seat.logicalId}',
              onPressed: _menu,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 24, height: 24),
              style: IconButton.styleFrom(minimumSize: const Size(24, 24), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
              icon: Icon(Icons.more_horiz, size: 16, color: k.muted),
            ),
          ]),
        ),
        // The context: 2 px along the bottom edge (over its hairline), from the left, no track.
        if (pct != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 2,
            child: Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                  widthFactor: (pct / 100).clamp(0.0, 1.0), child: ColoredBox(color: contextColor(pct, k), child: const SizedBox.expand())),
            ),
          ),
      ]),
    );
    })));
  }

  Widget _terminalBody(BuildContext context) => Builder(builder: (context) {
                final k = Tokens.of(context);
                const pad = 2.0;
                const size = 12.0;
                final line = size * terminalStyle(1).height;
                return Stack(children: [
                  Positioned.fill(child: Listener(
                    // The wheel, a trackpad swipe or a finger scroll tmux's history, as in the single terminal.
                    onPointerMove: (e) => _scroll.onPointerMove(e, line),
                    onPointerSignal: (e) => _scroll.onPointerSignal(e, line),
                    onPointerPanZoomUpdate: (e) => _scroll.onPanZoomUpdate(e, line),
                    child: ImageDropTarget(onPaste: (p) => _terminal.paste(quotedPaths(p)), child: CopyTerminalActions(terminal: _terminal, controller: _selection, child: TerminalView(
                  _terminal,
                  controller: _selection,
                  shortcuts: terminalShortcuts(),
                  focusNode: _focus,
                  autoResize: true,
                  autofocus: widget.big && !_chat,
                  theme: terminalTheme(k),
                  backgroundOpacity: 0,
                  textStyle: terminalStyle(size),
                  padding: const EdgeInsets.fromLTRB(8, pad, 8, pad),
                  simulateScroll: false,
                  onTapUp: (d, cell) => openLinkOnModClick(_terminal, d, cell),
                  onKeyEvent: shiftEnterNewline(_input),
                ))))),
                  // Scrolled back into tmux's history: the way back to the live output (typing does it too), as in the single terminal.
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _scroll.inCopyMode,
                      builder: (context, back, _) => !back
                          ? const SizedBox.shrink()
                          : FilledButton.icon(
                              onPressed: _scroll.toLive,
                              icon: const Icon(Icons.arrow_downward, size: 18),
                              label: const Text('Back to live'),
                            ),
                    ),
                  ),
                ]);
              });
}

/// The tile bar's Terminal | Chat toggle: one box 22 high, two 24 wide segments, the current one on the fill with an ink icon.
class _ViewToggle extends StatelessWidget {
  const _ViewToggle({required this.view, required this.views, required this.onChanged});
  final AgentView view;
  final AgentViews views;
  final ValueChanged<AgentView> onChanged;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    Widget segment(AgentView v, IconData icon, String label) {
      final why = views.whyNot(v);
      final on = view == v;
      final child = Semantics(
        button: true,
        selected: on,
        enabled: why == null,
        label: label,
        onTap: why == null ? () => onChanged(v) : null,
        excludeSemantics: true,
        child: InkWell(
          onTap: why == null && !on ? () => onChanged(v) : null,
          child: Container(
            width: 24,
            alignment: Alignment.center,
            color: on ? k.fill : null,
            child: Icon(icon, size: 14, color: on ? k.ink : (why == null ? k.muted : k.faint)),
          ),
        ),
      );
      return Tooltip(message: why == null ? label : '$label: $why', child: child);
    }

    return Container(
      height: 22,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(border: Border.all(color: k.border), borderRadius: BorderRadius.circular(kRadius)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        segment(AgentView.terminal, Icons.terminal, 'Terminal'),
        segment(AgentView.chat, Icons.chat_bubble_outline, 'Chat'),
      ]),
    );
  }
}
