import 'team_grid.dart';
import 'dart:async';

import 'rig/seat_actions.dart' show seatMenuRows;
import 'action_rows.dart' show showActionRows;
import 'package:flutter/material.dart';

import 'page_column.dart';
import '../data/fleet.dart';
import '../data/git_status.dart';
import '../data/host_store.dart' show isDesktop;
import '../data/rig_git.dart';
import '../data/rig_spec_source.dart';
import '../main.dart';
import '../models.dart';
import '../ssh/ssh_exec.dart';
import '../terminal/transport.dart';
import 'busy.dart';
import 'empty_note.dart';
import 'chat_screen.dart';
import 'common.dart';
import 'kit.dart';
import 'rig/overview_tab.dart';
import 'rig/rig_actions.dart';
import 'rig/team_details.dart' show TeamDetails;
import 'rig/team_header.dart' show teamHeader;
import 'rig/rig_tab_strip.dart';
import 'tiles_screen.dart' show TilesScreen, enlargeRequest, tilesEnlarge;
import 'open_agents_on.dart' show openAgentsOn;
import 'agent_view_switch.dart' show AgentView;
import 'rig/work_queue_screen.dart' show isOpenQueueState;
import 'rig/seat_sheet.dart';
import 'spec_editor_screen.dart';
import 'desktop_shell.dart' show dropPanelRoutes, showsInPanel;
import '../data/plugins.dart';
import 'needs_you_banner.dart' show inboxRequests;
import 'plugin_tab.dart';
import 'reveal.dart';
import 'theme.dart';
import 'terminal_screen.dart';

/// A rig in three tabs, Seats | Overview | Progress: a header with the rig's status and its options (⋯); Seats
/// (a List or a Map, opening on the Map), then Work, Code, Activity, what it made, Usage and its tools
/// ([RigBody]), then Progress.
///
/// Seats and the /api/ps row are polled every 5 s; the rig's event stream
/// fills Activity and triggers an early refresh when something happens.
class RigScreen extends StatefulWidget {
  const RigScreen({super.key, required this.rig, required this.projectName, this.initialTab = 0, this.tab = 0, this.open, this.pluginKey, this.enlarge});
  final Rig rig;
  final String projectName;

  /// Opens on this tab, or plugin tab (its key). Null: [initialTab] and [tab].
  final RigTab? open;
  final String? pluginKey;

  /// 1 opens a running rig on its Graph tab; the default opens on Agents.
  final int initialTab;

  /// 1 opens on Work; the default is as [initialTab].
  final int tab;

  /// Opens the Tiles with this seat enlarged.
  final String? enlarge;

  /// The screens of the rigs that are mounted (on any route), newest last: a chat over one sends its agent's Terminal to its tiles
  /// instead of opening a second client.
  static RigScreenState? liveFor(String rigId) => RigScreenState._live[rigId]?.lastOrNull;

  @override
  State<RigScreen> createState() => RigScreenState();
}

class RigScreenState extends State<RigScreen> with Polling {
  static final _live = <String, List<RigScreenState>>{};

  /// Shows the Agents tab (Team details from a chat over this screen).
  void showAgents() {
    if (_tab != RigTab.agents) setState(() => _tab = RigTab.agents);
  }

  /// This screen's route, to pop back to.
  Route<dynamic>? get route => ModalRoute.of(context);

  late Rig _rig = widget.rig;
  List<Seat> _seats = [];
  List<QueueItem> _queue = [];
  RigTopology? _topology;
  /// The rig folder's git and PR: the one reading every view of this rig shares ([RigGit]).
  RigGit? _feed;
  GitStatus? get _git => _feed?.value;
  String? get _gitError => _feed?.error;
  bool get _gitLoading => _feed?.loading ?? false;
  final List<RigEvent> _events = [];
  String? _error;
  /// Any action on this rig, from any trigger (its ⋯, a project row, the sidebar), or the spec editor.
  bool get _working => busyKeys.value.contains(_rig.id);

  /// Permission mode per seat, from seat status (the node row doesn't carry it).
  final Map<String, String?> _modes = {};

  /// The open tab. Graph only exists on a running rig: a stopped rig falls back to Agents.
  /// The open plugin tab's key (`pluginId/tabId`), or null while a built-in tab shows.
  late String? _plugin = widget.pluginKey;

  late RigTab _tab = widget.enlarge != null && widget.rig.status != 'stopped'
      ? RigTab.tiles
      : widget.open != null && rigTabs(widget.rig).contains(widget.open)
          ? widget.open!
          : widget.tab == 1
              ? RigTab.work
              : widget.initialTab == 1 && widget.rig.status != 'stopped'
                  ? RigTab.graph
                  : RigTab.agents;

  /// The Tiles are built when first opened and then kept (their terminals stay connected while another tab shows).
  late bool _tilesBuilt = _tab == RigTab.tiles;
  late String? _enlarge = widget.enlarge;

  StreamSubscription<RigEvent>? _eventSub;
  Timer? _reconnect;
  String? _lastEventId;
  VoidCallback? _unfocus; // keeps this rig's seats polled by the feed while open

  @override
  void initState() {
    super.initState();
    busyKeys.addListener(_onBusy);
    pluginStore.addListener(_onPlugins);
    (_live[widget.rig.id] ??= []).add(this);
    enlargeRequest.addListener(_onEnlarge);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (AppScope.read(context).active case final host?) _unfocus = fleet.feedFor(host).focus(_rig.id);
      _listen(replay: 20);
      _loadTopology();
      _bindGit();
    });
  }

  /// Its rig's work from any trigger started or finished: the bar follows. The status is read again by the feed
  /// refresh the action ends with (see the test).
  void _onBusy() {
    if (mounted) setState(() {});
  }

  /// An agent opened for this rig (the sidebar, a list) opens in the Tiles, enlarged: the tile's client is the agent's only one.
  /// From another tab that means going to the Tiles first.
  void _onEnlarge() {
    final r = enlargeRequest.value;
    if (r == null || r.rigId != _rig.id || _tab == RigTab.tiles || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
    final built = _tilesBuilt;
    setState(() {
      _tab = RigTab.tiles;
      _plugin = null;
      _tilesBuilt = true;
      if (!built) _enlarge = r.seat;
    });
    // Tiles not built yet take it as their first state; built ones take the request themselves.
    if (!built) enlargeRequest.value = null;
  }

  void _onPlugins() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    busyKeys.removeListener(_onBusy);
    pluginStore.removeListener(_onPlugins);
    _live[widget.rig.id]?.remove(this);
    enlargeRequest.removeListener(_onEnlarge);
    _unfocus?.call();
    _eventSub?.cancel();
    _reconnect?.cancel();
    _feed?.removeListener(_onGit);
    _feed?.unlisten();
    super.dispose();
  }

  /// The seats the host feed already holds for this rig, shown at once; the first answer replaces them.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_seats.isNotEmpty || _seeded) return;
    _seeded = true;
    if (AppScope.read(context).active case final host?) {
      _seats = fleet.feedFor(host).rigs.where((r) => r.rig.id == _rig.id).firstOrNull?.seats ?? [];
    }
  }

  bool _seeded = false;
  Future<void>? _loading;

  /// One read at a time: the daemon answers them one after another, and a read that outlasts the poll would only queue behind
  /// itself.
  @override
  Future<void> load() => _loading ??= _load().whenComplete(() => _loading = null);

  Future<void> _load() async {
    final api = AppScope.clientOf(context);
    if (api == null) return;
    try {
      // The seats first and alone: the daemon's slowest read (seconds), and the rest would only slow it. They show the
      // moment they arrive; the rig and its queue follow.
      final seats = await api.seats(_rig.id);
      if (!mounted) return;
      // The shells come from the host feed's last process scan.
      if (AppScope.read(context).active case final host?) fleet.feedFor(host).applyShells(seats);
      final changedShape = seats.length != _seats.length;
      setState(() {
        _seats = seats;
        _error = null;
      });
      if (changedShape) _loadTopology();
      _bindGit();
      _loadModes();
      final rest = await Future.wait([
        api.rig(_rig.id).catchError((_) => null),
        api.queue(rigName: _rig.name).catchError((_) => <QueueItem>[]),
      ]);
      if (!mounted) return;
      setState(() {
        _rig = (rest[0] as Rig?) ?? _rig;
        _queue = rest[1] as List<QueueItem>;
      });
    } catch (e) {
      // A slow or failed read leaves the seats already shown (the feed's, or the last answer): the next poll tries again.
      if (mounted && _seats.isEmpty) setState(() => _error = e.toString());
    }
  }

  void _loadModes() {
    final api = AppScope.clientOf(context);
    if (api == null) return;
    for (final s in _seats) {
      final key = _modeKey(s);
      if (!s.isAgent || _modes.containsKey(key)) continue;
      _modes[key] = null;
      api.permissionMode(s).then((m) {
        if (mounted) setState(() => _modes[key] = m);
      }, onError: (_) {});
    }
  }

  static String _modeKey(Seat s) => s.sessionName ?? s.logicalId;

  Future<void> _loadTopology() async {
    final api = AppScope.clientOf(context);
    if (api == null) return;
    try {
      final t = await api.topology(_rig.id);
      if (mounted) setState(() => _topology = t);
    } catch (_) {/* graph falls back to seats without edges */}
  }

  /// Listens to the shared reading of the rig's folder once the seats say where the rig works.
  void _bindGit() {
    final host = AppScope.read(context).active;
    final cwd = RigWithSeats(_rig, _seats).primaryCwd;
    final next = host == null || cwd == null ? null : RigGit.of(host, cwd);
    if (identical(next, _feed)) return;
    _feed?.removeListener(_onGit);
    _feed?.unlisten();
    _feed = next
      ?..addListener(_onGit)
      ..listen();
  }

  void _onGit() {
    if (mounted) setState(() {});
  }

  void _listen({int? replay}) {
    final api = AppScope.clientOf(context);
    if (api == null) return;
    _eventSub?.cancel();
    _eventSub = api.events(rigId: _rig.id, replay: replay, lastEventId: _lastEventId).listen(
      (e) {
        if (!mounted) return;
        _lastEventId = '${e.seq}';
        setState(() {
          _events.insert(0, e);
          if (_events.length > 20) _events.removeLast();
        });
        if (e.type == 'node.added' || e.type == 'node.removed') _loadTopology();
      },
      onError: (_) => _retryListen(),
      onDone: _retryListen,
    );
  }

  void _retryListen() {
    _reconnect?.cancel();
    _reconnect = Timer(const Duration(seconds: 5), () {
      // Last-Event-ID resumes; without one, ask for a short replay (an
      // absent replay would send the whole event log).
      if (mounted) _listen(replay: _lastEventId == null ? 20 : null);
    });
  }

  /// The global stream (from [Polling]) carries seat.activity_changed,
  /// which the rig stream never does, so it drives the reloads.
  @override
  bool wants(RigEvent e) =>
      e.rigId == _rig.id || e.type == 'seat.activity_changed' && _seats.any((s) => s.sessionName == e.sessionName);

  Future<void> _refreshAll() => Future.wait([load(), _loadTopology(), _feed?.refresh() ?? Future<void>.value()]);

  void _push(Widget w) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => w));

  /// An agent's terminal on the Mac opens in the rig's tiles, enlarged, so its one client is the tile's (a second would fight it
  /// for the window); the host brings the tiles up. Otherwise (a phone, a rig without tiles) it is a screen of its own.
  void _openTerminal(Seat s) {
    if (isDesktop && TilesScreen.tiled(s) && tilesEnlarge(_rig.id, s.logicalId)) return;
    _push(TerminalScreen(target: SeatTarget(_rig.name, s)));
  }
  void _openChat(Seat s) => _push(ChatScreen(rigName: _rig.name, seat: s, asChat: true));

  /// Claude Code seats open as a chat; everything else as a terminal. Both
  /// screens switch to the other.
  // The chat on a phone; on desktop ChatScreen opens the terminal.
  void _openSeat(Seat s) {
    if (isDesktop && openAgentsOn.value == AgentView.terminal && TilesScreen.tiled(s) && tilesEnlarge(_rig.id, s.logicalId)) return;
    _push(seatScreen(_rig.name, s));
  }

  /// A seat's ⋯ (and a long press on the Map): the agent list (Agent details is the seat sheet).
  Future<void> _seatSheet(Seat s) => showActionRows(
      context,
      s.logicalId,
      seatMenuRows(context, _rig.name, s,
          onChat: () => _openChat(s),
          onTerminal: () => _openTerminal(s),
          onRefresh: load,
          onDetails: () async {
            await showSeatSheet(context, _rig.name, s,
                queue: _queue,
                mode: _modes[_modeKey(s)],
                onChat: () => _openChat(s),
                onTerminal: () => _openTerminal(s),
                onEditSpec: () => _editSpec(s),
                onRefresh: load);
            // Its mode may have changed in there.
            if (!mounted) return;
            _modes.remove(_modeKey(s));
            _loadModes();
          }));

  /// Opens the visual editor on the spec this rig was launched from (see
  /// [locateRigSpec]), on [s]'s member when given.
  Future<void> _editSpec([Seat? s]) async {
    await exclusive(_rig.id, () => editRigSpec(context, _rig, _seats, projectName: widget.projectName, member: s?.logicalId));
  }

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, box) => _page(context, box.maxWidth >= 760));

  /// [wide]: the page has room for the Mac's header buttons; narrower, the actions are tiles under the subtitle.
  Widget _page(BuildContext context, bool wide) {
    if (_tab != RigTab.tiles) showsInPanel(context, 'rig:${_rig.id}'); // on Tiles the tiles say which agent is enlarged
    final host = AppScope.of(context).active;
    final open = _queue.where((q) => isOpenQueueState(q.state)).length;
    final tabs = rigTabs(_rig);
    final tab = tabs.contains(_tab) ? _tab : RigTab.agents;
    // The host's plugin tabs for a rig follow the built-in ones; one selected shows in the body's place.
    final plugins = host == null ? const <PluginTabRef>[] : pluginStore.tabsFor(host, PluginScreen.rig);
    final plugin = plugins.where((p) => p.key == _plugin).firstOrNull;
    final tabStrip = rigTabStrip(context,
        rig: _rig,
        open: open,
        agents: _seats.where((s) => s.isAgent).length,
        selected: plugin != null ? pluginTabId(plugin) : tab.name,
        onChanged: (id) => setState(() {
          final p = plugins.where((p) => pluginTabId(p) == id).firstOrNull;
          _plugin = p?.key;
          if (p == null) {
            _tab = RigTab.values.byName(id);
            if (_tab == RigTab.tiles) _tilesBuilt = true;
          }
        }));
    // One header on every view of a team, Mac and phone; the tab row is under it.
    final header = teamHeader(context,
        rig: _rig, seats: _seats, projectName: widget.projectName, bottom: tabStrip, onDeleted: () => _leaveRig(context, _rig.id));
    Widget body(RigTab t, bool wide) => switch (t) {
          // The Tiles are built when first opened and then kept, so their terminals stay connected behind the other tabs.
          RigTab.tiles => _tilesBuilt
              ? TilesScreen(rig: _rig, seats: _seats, projectName: widget.projectName, enlarge: _enlarge)
              : const SizedBox.shrink(),
          RigTab.output => const EmptyNote('Output', 'What the agents changed, made and run will show here.'),
          RigTab.details => TeamDetails(rig: _rig, seats: _seats, projectName: widget.projectName, onDeleted: () => _leaveRig(context, _rig.id)),
          _ => RigBody(
              part: switch (t) {
                RigTab.agents => RigPart.seats,
                RigTab.graph => RigPart.graph,
                _ => RigPart.work,
              },
              rig: _rig,
              seats: _seats,
              queue: _queue,
              events: _events,
              git: _git,
              gitError: _gitError,
              gitLoading: _gitLoading,
              busy: _working,
              topology: _topology,
              modes: _modes,
              onRefresh: _refreshAll,
              wide: wide,
              onOpenSeat: (s) => s.isAgent ? _openSeat(s) : _openTerminal(s),
              onSeatMore: _seatSheet,
              onGit: _git == null ? null : () => showGitSheet(context, _git!),
            ),
        };
    return Scaffold(
      body: Column(children: [
        header,
        if (_working) const LinearProgressIndicator(minHeight: 2),
        // One banner for all tabs; it sits under the header, so the header never moves.
        if (_error != null) ErrorBanner(_error!, margin: const EdgeInsets.fromLTRB(16, 12, 16, 0)),
        Expanded(
          // Wide is the body's own pane (not the window): 1000dp and up, every tab is two panes and uncapped; below it, the column.
          child: plugin != null && host != null
              ? PluginTabView(key: ValueKey('${_rig.id}|${plugin.key}'), host: host, item: plugin, env: rigPluginEnv(host, _rig, _seats))
              : LayoutBuilder(builder: (context, box) {
                  final wide = box.maxWidth >= 1000;
                  return SafeArea(
                    top: false,
                    bottom: false, // the bar under it takes the inset
                    // The graph uses the window's width (up to 1600), the Tiles all of it, the other tabs the usual column.
                    child: PageColumn(
                        alignment: Alignment.topLeft,
                        maxWidth: wide || tab == RigTab.tiles ? double.infinity : (tab == RigTab.graph ? 1600 : pageColumnWidth),
                        child: FadeOnChange(value: tab, child: IndexedStack(index: tabs.indexOf(tab), children: [for (final t in tabs) body(t, wide)]))),
                  );
                }),
        ),
        // A stopped rig keeps its green Restore in view; Stop and Delete are in the header's ⋯ and the Details tab.
        if (_rig.status == 'stopped')
          PageColumn(alignment: Alignment.topLeft, child: KillBar(primary: ('Restore team', Icons.play_arrow_rounded, _working ? null : () => restoreRigOnce(context, _rig)), const [])),
      ]),
    );
  }
}

/// Leaves the page of a rig that is gone: back one screen, or, when this is the root of the content panel (nothing
/// to go back to), the screen the panel shows with nothing selected, which the shell opens on request.
void _leaveRig(BuildContext context, String rigId) {
  if (!context.mounted) return;
  dropPanelRoutes(rigId);
  final nav = Navigator.of(context);
  if (nav.canPop()) {
    nav.pop();
  } else {
    inboxRequests.value++;
  }
}

/// Opens the visual editor on the spec [rig] was launched from (see
/// [locateRigSpec]), on [member] when given; says why when there's none.
Future<void> editRigSpec(BuildContext context, Rig rig, List<Seat> seats,
    {required String projectName, String? member}) async {
  final host = AppScope.read(context).active;
  final api = AppScope.clientOf(context);
  final cwd = RigWithSeats(rig, seats).primaryCwd;
  if (host == null || api == null) return;
  SshExec? ssh;
  try {
    ssh = await SshExec.connect(host);
    final spec = await locateRigSpec(ssh, api, rig, cwd);
    final why = spec == null ? specNotFound(rig, await api.rigSpecSource(rig.id).catchError((_) => null), cwd) : null;
    if (!context.mounted) return;
    if (spec != null) {
      Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) =>
              SpecEditorScreen(file: spec.file, text: spec.text, projectName: projectName, member: member)));
    } else {
      toast(context, why!);
    }
  } catch (e) {
    if (context.mounted) toast(context, 'Couldn\'t read the team file over SSH: $e');
  } finally {
    ssh?.close();
  }
}

/// "Running · up 2h 5m": the status word in its status color, the rest muted. The snapshot details are on Overview
/// ([OverviewTab.snapshotLine]), so the header stays one line.
class RigStatusLine extends StatelessWidget {
  const RigStatusLine(this.rig, {super.key});
  final Rig rig;


  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final status = rig.status.isEmpty ? rig.status : '${rig.status[0].toUpperCase()}${rig.status.substring(1)}';
    return Text.rich(
        TextSpan(children: [
          TextSpan(
              text: status, style: TextStyle(color: statusColorOf(k, rig.status), fontWeight: FontWeight.w600)),
          TextSpan(
            text: [
              '',
              if (rig.uptime != null) 'up ${rig.uptime}',
            ].join(' · '),
          ),
        ]),
        style: TextStyle(fontSize: kSmall, color: k.muted),
    );
  }
}

/// A team's screen: its frame with the tabs, opened on [open], or on the Tiles with [enlarge]'s agent enlarged.
Widget rigRoute(Rig rig, String projectName, {List<Seat>? seats, RigTab? open, String? enlarge, int initialTab = 0, int tab = 0, Key? key}) =>
    RigScreen(key: key, rig: rig, projectName: projectName, open: open, enlarge: enlarge, initialTab: initialTab, tab: tab);
