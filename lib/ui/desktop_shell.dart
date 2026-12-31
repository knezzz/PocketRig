import 'project_tile.dart';
import 'package:flutter/material.dart';
import 'rig/seat_actions.dart' show seatMenuRows;
import 'package:flutter/services.dart';

import 'app_icon.dart';
import '../data/fleet.dart';
import '../data/home_order.dart';
import '../data/host_store.dart' show isDesktop;
import '../data/ux_log.dart' show UxRouteObserver, uxRoutes;
import 'news.dart';
import 'needs_you_banner.dart' show inboxRequests;
import 'main_agent.dart' show MainMarkOfSeat;
import '../main.dart';
import '../models.dart';
import 'common.dart' show needsYouCount;
import 'usage_strip.dart' show UsageTopBar;
import 'command_palette.dart' show paletteCommands, projectFileCommands, shownProjectPath, showCommandPalette;
import 'action_rows.dart' show showActionRows;
import 'computer_page.dart' show ComputerPage;
import 'hosts_screen.dart' show HostsScreen;
import 'common.dart' show useHost;
import 'project_actions.dart' show openShell, removeFolder, showProjectActions, showShellActions;
import 'project_screen.dart';
import 'chat_screen.dart' show opensAsChat, seatScreen;
import '../data/projects.dart' show groupByWorktree;
import 'kit.dart' show NeedsBadge, FoldChevron, HoverBuilder, RemoveX, goneColor, NavRow, ShellMenu, AgentRow, NavGuides, navIndent, panelRouteName, navFillInset, navMouse, navSideInset, navSlotW, navIconGap, navTrailW, navTrailAlign, navRowTop, navNameLineH, navSecondLineH;
import 'loose_agent_screen.dart' show openLooseAgent, showLooseActions;
import 'terminal_screen.dart' show TerminalScreen;
import '../terminal/transport.dart' show SeatTarget;
import 'rig/rig_actions.dart' show showRigActions;
import 'rig/seat_sheet.dart' show showSeatSheet;
import 'rig/seats_tab.dart' show askLine, seatRowLine;
import 'team_grid.dart';
import 'usage_screen.dart' show UsageScreen;
import 'project_tally.dart' show SeatTally, rigStatus, looseState, hostActiveCounts;
import 'recent_screen.dart';
import 'new_sheet.dart' show showNew;
import 'folder_browser.dart' show chooseFolder;
import 'rigs_home.dart';
import 'host_color.dart';
import 'status_shape.dart';
import 'subagent_open.dart';
import 'reveal.dart';
import 'theme.dart';
import 'account_lines.dart';
import 'rig_screen.dart' show RigScreen;
import 'team_view_button.dart';
import 'tiles_screen.dart';
import 'questions_tab.dart' show asksSpoken, openAsksOf, statusOf;

/// Narrower than this, the desktop window uses the phone layout.
const desktopPanesMinWidth = 1000.0;

/// The detail pane of a wide desktop window. Screens open seats, specs and
/// worktrees there through [detailNavigator].
class DetailPane extends InheritedWidget {
  const DetailPane({super.key, required this.nav, required super.child});
  final GlobalKey<NavigatorState> nav;

  @override
  bool updateShouldNotify(DetailPane old) => nav != old.nav;
}

/// Where a list opens what was tapped: the detail pane when the desktop
/// shows one (cleared down to whatever still has unsaved edits), else the
/// list's own navigator.
/// The shell's own way to the Usage page (the sidebar card lights on the Mac); null with no shell on screen.
VoidCallback? _shellOpensUsage;

/// The one way to the Usage page: through the shell when there is one, else a route on the detail navigator.
void openUsage(BuildContext context) {
  final shell = _shellOpensUsage;
  shell != null ? shell() : detailNavigator(context).push(MaterialPageRoute<void>(builder: (_) => const UsageScreen()));
}

NavigatorState detailNavigator(BuildContext context) {
  final own = Navigator.of(context);
  final pane = context.getInheritedWidgetOfExactType<DetailPane>()?.nav.currentState;
  if (pane == null || identical(pane, own)) return own;
  return _cleared(pane);
}

/// A page of the pane that what opens from it stays on top of, as the first route does (Teams and worktrees, under Status).
const paneRootRoute = 'pane-root';

NavigatorState _cleared(NavigatorState pane) =>
    pane..popUntil((r) => r.isFirst || r.settings.name == paneRootRoute || r.popDisposition == RoutePopDisposition.doNotPop);

GlobalKey<NavigatorState>? _shown;

/// The phone's content panel history: what the drawer or a screen opened goes on a stack, and Back pops it.
_PanelHistory? _panelHistory;

/// A rig was deleted: its entries in the phone's panel history go, so Back never lands on a dead page.
void dropPanelRoutes(String rigId) {
  final h = _panelHistory;
  if (h == null) return;
  for (final r in [...h.routes]) {
    if (r != h.top && !r.isFirst && _inRig(r.settings.name ?? '', rigId)) h.nav?.removeRoute(r);
  }
}

/// What the content panel shows, for the sidebar to highlight: `project:<path>`, `rig:<rig id>` or
/// `seat:<rig id>/<seat>` (a loose agent's rig id is empty). Null for anything else.
final panelShows = ValueNotifier<String?>(null);

/// [panelShows] for a computer's page: its own row in the sidebar is lit, and none of the top rows.
const computerPanel = 'computer:';

/// Called from a screen's build: while it's the top screen of the content panel, the sidebar highlights [key].
/// Depends on the route, so a screen uncovered by a pop reports itself again.
void showsInPanel(BuildContext context, String key) {
  final route = ModalRoute.of(context);
  final pane = context.getInheritedWidgetOfExactType<DetailPane>()?.nav.currentState;
  if (route == null || !route.isCurrent || pane == null || route.navigator != pane) return;
  if (panelShows.value != key) WidgetsBinding.instance.addPostFrameCallback((_) => panelShows.value = key);
}

/// [panel] shows rig [rigId] or one of its agents.
bool _inRig(String panel, String rigId) => panel == 'rig:$rigId' || panel.startsWith('seat:$rigId/');

/// What a worktree's page reports to [showsInPanel], so its row in the sidebar is selected.
String worktreePanelKey(String project, String name) => 'worktree:$project/$name';

// A loose agent (no rig) is keyed by its tmux session: its name is its chat title, which changes.
String seatPanelKey(Seat s) => 'seat:${s.rigId}/${s.rigId.isEmpty ? s.sessionName ?? s.logicalId : s.logicalId}';

/// How a rig's seat opens, from the sidebar, the palette, Home, the Work board: an agent with a tile opens enlarged in its rig's tiles
/// ([openRig]), as a double click there does, unless the setting is Chat (then its chat); a shell its screen. [screen] is the page
/// when it is not the tile (default [seatScreen]); given, it is always the page.
void openSeat(BuildContext context, String rigName, Seat s, void Function({String? enlarge}) openRig, {Widget Function()? screen}) =>
    screen == null && TilesScreen.tiled(s) && !opensAsChat(s)
        ? openRig(enlarge: s.logicalId)
        : detailNavigator(context).push(MaterialPageRoute<void>(builder: (_) => screen?.call() ?? seatScreen(rigName, s)));

/// [openSeat] for a seat of [host]'s rig named [rigName], from anywhere under the shell: the one way an agent opens.
void openSeatInShell(BuildContext context, Host host, String rigName, Seat s, {Widget Function()? screen}) {
  useHost(context, host);
  final shell = context.findAncestorStateOfType<_AppShellState>();
  final project = fleet.feedFor(host).projects.where((p) => p.rigs.any((r) => r.rig.name == rigName)).firstOrNull;
  final r = project?.rigs.where((r) => r.rig.name == rigName).firstOrNull;
  openSeat(context, rigName, s, ({enlarge}) {
    if (shell != null && project != null && r != null) return shell._openRig(host, project.path, project.name, r, enlarge: enlarge);
    detailNavigator(context).push(MaterialPageRoute<void>(builder: (_) => screen?.call() ?? seatScreen(rigName, s)));
  }, screen: screen);
}

/// The detail pane while a wide desktop window shows one, cleared for a new
/// screen; null otherwise. For openers outside any list (alerts, the banner).
NavigatorState? shownDetailPane() => switch (_shown?.currentState) { final n? => _cleared(n), null => null };

/// The page of a project that left the list was the panel's root: the shell goes back to the Rigs home, as for a sidebar row.
/// True when the shell had the project open and went home.
bool leaveRemovedProject(BuildContext context, String path) => context.findAncestorStateOfType<_AppShellState>()?._unpinned(path) ?? false;

/// The one shell, on desktop and phone: the sidebar tree (permanent when wide, else a drawer) beside the content
/// panel, which opens on the Inbox, or on Settings until a host exists.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  /// The app opens on Needs you. Tests of the Teams home start there instead.
  @visibleForTesting
  static bool debugStartOnTeams = false;
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final _detail = GlobalKey<NavigatorState>();
  final _scaffold = GlobalKey<ScaffoldState>();
  String? _project;

  /// The Inbox, or the hosts settings, fill the content panel instead of a project.
  bool _inbox = true;
  bool _settings = false;

  /// The News list fills the panel.
  bool _news = false;

  /// The Rigs home fills the panel.
  bool _home = false;

  /// The sidebar folded away, so the content panel gets the whole width.
  bool _collapsed = false;
  void _toggleCollapsed() => setState(() => _collapsed = !_collapsed);

  /// The sidebar's width while its border is dragged; the store keeps it from the drag's end.
  double? _dragWidth;
  static const _sidebarMin = 200.0, _sidebarMax = 480.0;

  /// At most 480, and never so wide the panel drops under 560 in the smallest desktop window.
  double _clampWidth(double w, double window) => w.clamp(_sidebarMin, (window - 560).clamp(_sidebarMin, _sidebarMax));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // First run: the panel opens on Settings (its initial route), until a host exists.
    if (!_started) {
      _started = true;
      _settings = AppScope.of(context).active == null;
      _home = !_settings && AppShell.debugStartOnTeams;
      _inbox = !_settings && !AppShell.debugStartOnTeams;
      _waitedOnHosts = _settings && !AppScope.of(context).loaded;
    }
    // The saved computers arrived after the panel opened on first-run Settings (the keychain was locked at launch): the sidebar
    // and the bar already list them, so the panel moves on to where a launch with computers starts, not left on Settings.
    if (_waitedOnHosts && AppScope.of(context).active != null) {
      _waitedOnHosts = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_settings) return;
        AppShell.debugStartOnTeams ? _openHome() : _openInbox();
      });
    }
  }

  bool _waitedOnHosts = false;

  bool _started = false;

  /// The UX log's view of the content panel's screens.
  final _ux = UxRouteObserver();
  late final _history = _PanelHistory(() {
    // The drawer's edge drag steps aside while Back has somewhere to go: the edge swipe goes back, the lip opens the drawer.
    if (mounted) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? setState(() {}) : null);
  });

  @override
  void initState() {
    super.initState();
    _panelHistory = _history;
    _shown = _detail;
    _shellOpensUsage = _openUsage;
    inboxRequests.addListener(_openInbox);
    newsRequests.addListener(_onNewsRequest);
    subagentRequests.addListener(_openSubagent);
  }

  @override
  void dispose() {
    if (_shown == _detail) _shown = null;
    if (identical(_shellOpensUsage, _openUsage)) _shellOpensUsage = null;
    if (_panelHistory == _history) _panelHistory = null;
    inboxRequests.removeListener(_openInbox);
    newsRequests.removeListener(_onNewsRequest);
    subagentRequests.removeListener(_openSubagent);
    super.dispose();
  }

  /// Puts [screen] at the root of the content panel, in place of what was there. A route holding unsaved edits stays:
  /// the screen goes on top of it instead.
  void _show(Widget screen, {String? id}) {
    // The panel's observer sees a push, not this replace, so the drawer closes here.
    _scaffold.currentState?.closeDrawer();
    if (!isDesktop) {
      // The phone keeps a history: Back returns to the screen before, and the screen already on top isn't pushed again.
      if (id != null && _history.top?.settings.name == id) return;
      _detail.currentState!.push(MaterialPageRoute<void>(settings: RouteSettings(name: id), builder: (_) => screen));
      return;
    }
    final nav = _cleared(_detail.currentState!);
    // Named, so its header shows no back arrow: a page the sidebar opened is a panel root, not a step in a stack.
    final route = MaterialPageRoute<void>(settings: const RouteSettings(name: panelRouteName), builder: (_) => screen);
    if (nav.canPop()) {
      nav.push(route);
    } else {
      nav.pushReplacement(route);
    }
  }

  /// A sidebar subagent row: its log, as a chat, in the content panel (the screen the chat's Subagents list opens).
  void _openSubagent() {
    final r = lastSubagentRequest;
    if (r == null) return;
    useHost(context, r.host);
    _show(subagentScreen(r.parent, r.sub), id: 'sub:${r.sub.agentId}');
  }

  /// The command palette: the shown object's actions, each host's, and where to go. Desktop only.
  void _openPalette() {
    if (!isDesktop) return;
    // The commands are built and run with the content pane's context: screens they open land in the panel (the
    // sidebar stays), as from a row's ⋯, not on the root navigator.
    final pane = _detail.currentContext ?? context;
    final active = AppScope.read(context).active;
    final project = active == null ? null : shownProjectPath(active);
    showCommandPalette(
        context,
        paletteCommands(pane,
            onInbox: _openInbox,
            onNews: _openNews,
            onSettings: _openSettings,
            onProject: _pick,
            onRig: (host, project, r) => _openRig(host, project.path, project.name, r),
            onSeat: (host, project, r, s) {
              useHost(context, host);
              openSeat(pane, r.rig.name, s, ({enlarge}) => _openRig(host, project.path, project.name, r, enlarge: enlarge));
            },
            onLoose: (host, project, a) {
              useHost(context, host);
              openLooseAgent(detailNavigator(pane), a, project.rigs);
            }),
        files: project == null ? null : projectFileCommands(pane, active!, project));
  }

  /// A project of [host]: the screens below read the active host, so it becomes the active one.
  void _pick(Host host, String project) {
    useHost(context, host);
    uxRoutes.tab('Projects');
    setState(() {
      _project = project;
      _inbox = false;
      _news = false;
      _home = false;
      _settings = false;
    });
    _show(ProjectScreen(path: project), id: 'project:$project');
  }

  /// A running rig: its tiles fill the content panel, whatever was showing, another rig's tiles included. [enlarge]
  /// is an agent of it, enlarged as by a double click; tiles of that rig already on top just enlarge it.
  void _openRig(Host host, String project, String projectName, RigWithSeats r, {String? enlarge}) {
    useHost(context, host);
    setState(() {
      _project = project;
      _inbox = false;
      _news = false;
      _home = false;
      _settings = false;
    });
    if (!isDesktop) {
      final home = rigHome(r, projectName, enlarge: enlarge);
      _show(home, id: home is RigScreen ? 'rig:${r.rig.id}' : 'seat:${r.rig.id}/$enlarge');
      return;
    }
    // The sidebar's click is the tiles of a running rig, or its details as Settings says (the page of a stopped one); the other is one click
    // away on its bar.
    if (enlarge != null && r.rig.status != 'stopped' && tilesEnlarge(r.rig.id, enlarge)) return;
    final home = rigHome(r, projectName, enlarge: enlarge, key: ValueKey('${host.id}:${r.rig.id}'));
    _show(home, id: home is RigScreen ? 'rig:${r.rig.id}' : null);
  }

  /// A computer's page (Overview, Settings, Usage, Schedules, Plugins) in the content panel.
  void _openComputer(Host host) {
    useHost(context, host);
    setState(() {
      _project = null;
      _inbox = false;
      _news = false;
      _home = false;
      _settings = false;
    });
    _show(ComputerPage(host: host), id: '$computerPanel${host.id}');
  }

  void _openSettings() {
    setState(() {
      _settings = true;
      _inbox = false;
      _news = false;
      _home = false;
      _project = null;
    });
    panelShows.value = null;
    uxRoutes.tab('Settings');
    if (!isDesktop) return _phoneRoot(const HostsScreen(), 'settings');
    _show(const HostsScreen(), id: 'settings');
  }

  void _openUsage() {
    if (!isDesktop) {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const UsageScreen()));
      return;
    }
    setState(() {
      _settings = false;
      _inbox = false;
      _news = false;
      _home = false;
      _project = null;
    });
    panelShows.value = null;
    uxRoutes.tab('Usage');
    _show(const UsageScreen(), id: 'usage');
  }

  /// The Rigs home: every host's projects, their rigs and the agents running outside a rig, as cards.
  void _openHome() {
    setState(() {
      _home = true;
      _inbox = false;
      _news = false;
      _settings = false;
      _project = null;
    });
    panelShows.value = null;
    uxRoutes.tab('Teams');
    if (!isDesktop) {
      _phoneRoot(const RigsHome(), 'rigs');
      return;
    }
    _show(const RigsHome());
  }

  /// The phone's bottom bar: a tab is the bottom of the panel's history (Back from it leaves the app), not a screen on top of the last.
  void _phoneRoot(Widget screen, String id) {
    _scaffold.currentState?.closeDrawer();
    if (_history.routes.length == 1 && _history.top?.settings.name == id) return;
    _detail.currentState!.pushAndRemoveUntil(
        PageRouteBuilder<void>(settings: RouteSettings(name: id), pageBuilder: (_, __, ___) => screen), (_) => false);
  }

  void _openInbox() {
    setState(() {
      _inbox = true;
      _news = false;
      _home = false;
      _settings = false;
      _project = null;
    });
    panelShows.value = null;
    uxRoutes.tab('Needs you');
    if (!isDesktop) return _phoneRoot(const RecentScreen(), 'inbox');
    _show(const RecentScreen(), id: 'inbox');
  }

  void _onNewsRequest() => _openNews(newsRequests.value?.open);

  /// All posts; [open] is the one to show beside the list (the Mac).
  void _openNews([String? open]) {
    setState(() {
      _news = true;
      _inbox = false;
      _home = false;
      _settings = false;
      _project = null;
    });
    panelShows.value = null;
    uxRoutes.tab('News');
    if (!isDesktop) return _phoneRoot(NewsScreen(open: open), 'news');
    _show(NewsScreen(open: open), id: 'news');
  }

  /// Adds a folder to the project list (a pin, as on the phone) and opens it.
  Future<void> _addFolder(Host host) async {
    // This Mac: the system picker; another host: the in-app browser over SSH.
    final path = await chooseFolder(context, host);
    if (path == null || !mounted) return;
    await AppScope.read(context).pinFolder(host, path);
    if (mounted) _pick(host, path);
  }

  /// A folder was unpinned from its list: if it is the open project, back to the Rigs home.
  bool _unpinned(String path) {
    if (!mounted || _project != path) return false;
    _openHome();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    // First run: nothing to show until a host exists.
    if (store.active == null && !_settings) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _openSettings() : null);
    return LayoutBuilder(builder: (context, box) => _build(context, box.maxWidth >= desktopPanesMinWidth, box.maxWidth));
  }

  Widget _build(BuildContext context, bool wide, double window) {
    final k = Tokens.of(context);
    final store = AppScope.of(context);
    final sideW = _clampWidth(_dragWidth ?? store.sidebarWidth, window);
    final sidebar = ValueListenableBuilder<String?>(
        valueListenable: panelShows,
        builder: (context, shows, _) {
          final aside = shows?.startsWith(computerPanel) ?? false;
          return _Sidebar(
      hosts: store.hosts,
      active: store.active?.id,
      project: _project,
      inbox: _inbox && !aside,
      news: _news && !aside,
      home: _home && !aside,
      settings: _settings && !aside,
      onHome: _openHome,
      onSearch: isDesktop ? _openPalette : null,
      onInbox: _openInbox,
      onNews: _openNews,
      onSettings: _openSettings,
      onPick: _pick,
      onRig: _openRig,
      onAdd: _addFolder,
      onComputer: _openComputer,
      onCollapse: wide ? _toggleCollapsed : null,
    );
        });
    final panel = NavigatorPopHandler(
      onPopWithResult: (_) => _detail.currentState?.maybePop(),
      // Its own node: the route barrier inside would otherwise hide the sidebar from screen readers.
      child: Semantics(container: true, child: Navigator(
        key: _detail,
        // A pick closes the drawer, whichever way it got there.
        observers: [_DrawerCloser(() => _scaffold.currentState?.closeDrawer()), _history, _ux],
        onGenerateRoute: (_) => PageRouteBuilder(
            settings: RouteSettings(
                name: AppScope.of(context).active == null ? 'settings' : (AppShell.debugStartOnTeams ? 'rigs' : 'inbox')),
            pageBuilder: (c, a, b) => AppScope.of(c).active == null
                ? const HostsScreen()
                : AppShell.debugStartOnTeams
                    ? const RigsHome()
                    : const RecentScreen()),
      )),
    );
    return DetailPane(
      nav: _detail,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.backslash, meta: true): _toggleCollapsed,
          // ⌘⇧P (Ctrl+Shift+P off the Mac): the command palette.
          const SingleActivator(LogicalKeyboardKey.keyK, meta: true): _openPalette,
          const SingleActivator(LogicalKeyboardKey.keyP, meta: true, shift: true): _openPalette,
          const SingleActivator(LogicalKeyboardKey.keyP, control: true, shift: true): _openPalette,
        },
        child: Scaffold(
          key: _scaffold,
          drawer: wide ? null : Drawer(shape: const RoundedRectangleBorder(), child: sidebar),
          // The phone's four places, on its tab screens only (a screen opened from one covers the bar, Back returns to it).
          bottomNavigationBar: wide || isDesktop || _history.routes.length > 1 ? null : _PhoneBar(
            selected: switch (_history.top?.settings.name) { 'inbox' => 1, 'news' => 2, 'settings' => 3, _ => 0 },
            onHome: _openHome,
            onInbox: _openInbox,
            onNews: _openNews,
            onSettings: _openSettings,
          ),
          drawerEnableOpenDragGesture: !_history.canGoBack,
          body: UsageTopBar(host: store.active, child: Stack(children: [
            Row(children: [
            Reveal(
              open: wide && !_collapsed,
              axis: Axis.horizontal,
              child: Row(children: [
                SizedBox(key: const ValueKey('sidebar'), width: sideW, child: sidebar),
                VerticalDivider(width: 1, color: k.border),
              ]),
            ),
            Expanded(
              // The menu button for the panel's root screen: opens the drawer, or unfolds the sidebar.
              child: wide && !_collapsed
                  ? panel
                  : ShellMenu(
                      open: wide ? _toggleCollapsed : () => _scaffold.currentState?.openDrawer(), child: panel),
            ),
            ]),
            // The Needs you tab has its bar badge: no handle there.
            if (!wide && _history.top?.settings.name != 'inbox') _DrawerLip(open: () => _scaffold.currentState?.openDrawer()),
            // The border, grabbed over 7dp (3 each side of the line): drag to resize, kept when the drag ends.
            if (wide && !_collapsed)
              Positioned(
                left: sideW - 3,
                top: 0,
                bottom: 0,
                width: 7,
                child: MouseRegion(
                  cursor: SystemMouseCursors.resizeColumn,
                  child: GestureDetector(
                    key: const ValueKey('sidebar-resize'),
                    behavior: HitTestBehavior.translucent,
                    onHorizontalDragUpdate: (d) => setState(() => _dragWidth = _clampWidth(sideW + d.delta.dx, window)),
                    onHorizontalDragEnd: (_) {
                      if (_dragWidth != null) store.setSidebarWidth(_dragWidth!);
                    },
                  ),
                ),
              ),
          ])),
        ),
      ),
    );
  }
}

/// Keeps the phone panel's routes, to know the top one, whether Back has somewhere to go, and what to drop.
class _PanelHistory extends NavigatorObserver {
  _PanelHistory(this.changed);
  final VoidCallback changed;
  final routes = <Route<dynamic>>[];
  Route<dynamic>? get top => routes.lastOrNull;
  bool get canGoBack => routes.length > 1;
  NavigatorState? get nav => navigator;
  void _set(void Function() f) {
    f();
    changed();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _set(() => routes.add(route));
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _set(() => routes.remove(route));
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _set(() => routes.remove(route));
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) => _set(() {
        final i = routes.indexOf(oldRoute!);
        if (i < 0 || newRoute == null) return;
        routes[i] = newRoute;
      });
}

/// The phone's bottom bar: Home, Needs you (with the count of what waits on you), News and Settings.
class _PhoneBar extends StatelessWidget {
  const _PhoneBar({required this.selected, required this.onHome, required this.onInbox, required this.onNews, required this.onSettings});
  final int selected;
  final VoidCallback onHome, onInbox, onNews, onSettings;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: needsYouCount,
        builder: (context, needs, _) => NavigationBar(
          selectedIndex: selected,
          onDestinationSelected: (i) => [onHome, onInbox, onNews, onSettings][i](),
          destinations: [
            const NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
            NavigationDestination(
              icon: _IconWithCount(needs, const Icon(Icons.inbox_outlined)),
              selectedIcon: _IconWithCount(needs, const Icon(Icons.inbox)),
              label: 'Needs you',
              tooltip: needs > 0 ? 'Needs you, $needs waiting' : 'Needs you',
            ),
            const NavigationDestination(icon: Icon(Icons.article_outlined), selectedIcon: Icon(Icons.article), label: 'News'),
            const NavigationDestination(icon: Icon(Icons.tune), label: 'Settings'),
          ],
        ),
      );
}

/// An icon with the needs-you count at its top right (none at zero).
class _IconWithCount extends StatelessWidget {
  const _IconWithCount(this.count, this.icon);
  final int count;
  final Widget icon;

  @override
  Widget build(BuildContext context) {
    return Stack(clipBehavior: Clip.none, children: [
      icon,
      if (count > 0)
        Positioned(
          left: 13,
          top: -6,
          child: NeedsBadge(count),
        ),
    ]);
  }
}

class _DrawerCloser extends NavigatorObserver {
  _DrawerCloser(this.close);
  final VoidCallback close;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => close();
}

/// Tree geometry. A row is [12dp per level][16 fold slot][8][16 icon slot][18][label … trailing]; the guides run down the
/// middle of the fold slot of each ancestor.
const _slotW = navSlotW, _agentGap = 18.0;

/// A team's fold chevron is at the row's right edge, like every other row's: its icon is not inset.
const _teamIconInset = 0.0;

/// A computer's row keeps its chevron before the icon with a mouse (36).
double get _hostIconInset => _mouse() ? 36.0 : 0.0;

/// Indent per level and the side inset of a row: roomier for a finger than for a mouse.
double get _indent => navIndent();
double get _sideInset => navSideInset();

/// Rows are 48dp for a finger, 28 with a mouse. A desktop starts dense, before any pointer event.
bool _mouse() => navMouse();

/// The four levels of the tree. Their look is set here and nowhere else.
enum _Level { host, project, rig, agent }

TextStyle _labelStyle(BuildContext context, _Level? level, {Color? color, bool strong = false}) {
  final k = Tokens.of(context);
  return switch (level) {
    // Section label: uppercase mono, in the host's color.
    _Level.host => metaText(context, weight: FontWeight.w700, color: color ?? k.ink),
    // Bold ink.
    _Level.project => TextStyle(fontSize: kText, fontWeight: strong ? FontWeight.w800 : FontWeight.w700, color: k.ink),
    // Normal weight, a lighter grey.
    _Level.rig => TextStyle(fontSize: kText, fontWeight: strong ? FontWeight.w600 : FontWeight.w400, color: strong ? k.ink : k.muted),
    _ => TextStyle(
        fontSize: kText, fontWeight: strong ? FontWeight.w600 : FontWeight.w400, color: color ?? k.ink),
  };
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.hosts,
    required this.active,
    required this.project,
    required this.inbox,
    required this.news,
    required this.home,
    required this.settings,
    required this.onHome,
    this.onSearch,
    required this.onInbox,
    required this.onNews,
    required this.onSettings,
    required this.onPick,
    required this.onRig,
    required this.onAdd,
    required this.onComputer,
    this.onCollapse,
  });
  final List<Host> hosts;
  final String? active;
  final String? project;
  final bool inbox;
  final bool news;
  final bool home;
  final bool settings;
  final VoidCallback onHome;

  /// Opens the command palette (the Mac); null where there is none.
  final VoidCallback? onSearch;
  final VoidCallback onInbox;
  final VoidCallback onNews;
  final VoidCallback onSettings;
  final void Function(Host, String) onPick;
  final void Function(Host, String project, String projectName, RigWithSeats rig, {String? enlarge}) onRig;
  final void Function(Host) onAdd;
  final void Function(Host) onComputer;

  /// The header's fold button (desktop); null where the sidebar is a drawer.
  final VoidCallback? onCollapse;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    // Drops the feeds of removed hosts; each section listens to its own feed, so none restarts on a rebuild.
    fleet.sync(hosts);
    return AccountsWatch(child: ColoredBox(
      color: k.headerFill,
      child: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: RefreshIndicator(
          onRefresh: () => Future.wait([for (final h in hosts) fleet.feedFor(h).refresh(scan: true)]),
          child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.fromLTRB(0, 4, 0, 14), children: [
            // Search (the command palette; the Mac) and the New sheet, above the Rigs and Inbox rows. Not in a phone's
            // drawer: New is on the Teams page there.
            if (isDesktop || onCollapse != null)
            Padding(
              padding: EdgeInsets.fromLTRB(_sideInset, 4, _sideInset + navFillInset, 6),
              child: Row(children: [
                if (onSearch != null)
                  Expanded(
                    child: Semantics(
                      button: true,
                      label: 'Search',
                      excludeSemantics: true,
                      onTap: onSearch,
                      child: Material(
                        color: k.control,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius), side: BorderSide(color: k.border)),
                        child: InkWell(
                          onTap: onSearch,
                          child: Padding(
                            // The same grid as the rows below: fill inset 6, an icon in the 16 slot, the 9 gap. 32 tall (the block 42 with its 4 and 6).
                            padding: const EdgeInsets.symmetric(horizontal: navFillInset),
                            child: SizedBox(height: 32, child: Row(children: [
                              SizedBox(width: navSlotW, child: Center(child: Icon(Icons.search, size: 16, color: k.muted))),
                              const SizedBox(width: navIconGap),
                              Expanded(child: Text('Search', style: TextStyle(fontSize: kText, color: k.muted))),
                              Text('⌘K', style: metaText(context, color: k.faint)),
                            ])),
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  const Spacer(),
                const SizedBox(width: 8),
                // New agent, shell or rig: the sheet with its location and worktree.
                IconButton.outlined(
                    tooltip: 'New…',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => showNew(context),
                    icon: const Icon(Icons.add, size: 18)),
                if (onCollapse != null)
                  IconButton(
                    tooltip: 'Hide sidebar (⌘\\)',
                    visualDensity: VisualDensity.standard,
                    padding: EdgeInsets.zero,
                    constraints: BoxConstraints.tightFor(width: navTrailW(), height: 32),
                    style: IconButton.styleFrom(minimumSize: Size(navTrailW(), 32), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                    onPressed: onCollapse,
                    icon: const Icon(Icons.keyboard_double_arrow_left, size: 18),
                  ),
              ]),
            ),
            NavRow(
              leading: const Icon(Icons.home_outlined, size: 16),
              label: 'Home',
              selected: home,
              onTap: onHome,
            ),
            ValueListenableBuilder<int>(
              valueListenable: needsYouCount,
              builder: (context, needs, _) => NavRow(
                leading: const Icon(Icons.inbox_outlined, size: 16),
                label: 'Needs you',
                count: needs,
                selected: inbox,
                onTap: onInbox,
              ),
            ),
            NavRow(
              leading: const Icon(Icons.article_outlined, size: 16),
              label: 'News',
              selected: news,
              onTap: onNews,
            ),
            // Projects of every computer in one list (the canvas), then the offline computers as quiet rows.
            ListenableBuilder(
              listenable: Listenable.merge([for (final h in hosts) fleet.feedFor(h), panelShows, fleet, AppScope.of(context)]),
              builder: (context, _) => _Projects(hosts: hosts, active: active, onPick: onPick, onRig: onRig, onAdd: onAdd, onComputer: onComputer),
            ),
          ]),
        )),
        // Settings (computers, accounts, plugins) at the bottom, under a rule so no half row shows behind it. Usage is the bar under the
        // title bar, and Settings › Usage.
        Divider(height: 1, color: k.border),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: NavRow(leading: Icon(Icons.tune, size: 16, color: k.muted), label: 'Settings', selected: settings, onTap: onSettings),
        ),
        ]),
      ),
    ));
  }
}

/// A computer's header row: its colour, its name, and a chevron that folds the projects under it (kept across launches in
/// [HostStore.hostFolds]). The sidebar's and the Home's alike. A folded computer keeps what needs you on its row, as a count.
/// [onTap] is the row's own tap (the sidebar opens the computer's page); without one, the whole row folds it (the Home), and a
/// screen reader gets one control, 'Fold homelab' with its expanded state, not the row and its chevron.
class HostHeaderRow extends StatelessWidget {
  const HostHeaderRow({super.key, required this.host, this.onTap, this.selected = false});
  final Host host;
  final VoidCallback? onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final store = AppScope.of(context);
    final folded = store.hostFolds.contains(host.id);
    final needs = folded ? hostActiveCounts(host).needs : 0;
    void toggle() => store.setHostFold(host.id, !folded);
    final said = needs > 0 ? '$needs ${needs == 1 ? 'needs' : 'need'} you' : '';
    final row = _Row(
      level: _Level.host,
      leading: Container(width: 10, height: 10, decoration: BoxDecoration(color: hostTextColor(host, k), borderRadius: BorderRadius.circular(2))),
      label: host.name,
      labelColor: fleet.feedFor(host).error != null ? Status.failed.color(k) : null,
      words: said,
      tally: needs > 0 ? NeedsBadge(needs) : null,
      selected: selected,
      onTap: onTap ?? toggle,
      view: folded ? RigView.collapsed : RigView.all,
      onFold: toggle,
      foldWords: (open) => open ? 'Fold ${host.name}' : 'Open ${host.name}',
      foldLeft: _mouse(),
      slot: _slotW + _hostIconInset,
      moreButton: false,
    );
    if (onTap != null) return row;
    return Semantics(
      button: true,
      expanded: !folded,
      label: [folded ? 'Open ${host.name}' : 'Fold ${host.name}', if (said.isNotEmpty) said].join(', '),
      onTap: toggle,
      excludeSemantics: true,
      child: row,
    );
  }
}

/// The Computers label (with the ⋯ menu), then each computer as a row: its fold arrow (a 44 px target; folding hides its projects and is
/// kept), its name (opens the computer's page), and under it its projects, or for an offline one the reason with Retry.
class _Projects extends StatelessWidget {
  const _Projects({required this.hosts, required this.active, required this.onPick, required this.onRig, required this.onAdd, required this.onComputer});
  final List<Host> hosts;
  final String? active;
  final void Function(Host, String) onPick;
  final void Function(Host, String project, String projectName, RigWithSeats rig, {String? enlarge}) onRig;
  final void Function(Host) onAdd;
  final void Function(Host) onComputer;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final store = AppScope.of(context);
    final shown = liveHostsFirst(hosts);
    final live = [for (final h in shown) if (fleet.feedFor(h).error == null) h];
    final nothing = [for (final h in live) ...fleet.feedFor(h).projects].isEmpty;
    final addable = live;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: EdgeInsets.fromLTRB(navSideInset() + navFillInset, 8, navSideInset() + navFillInset, 0),
        // A Material of its own: the buttons' ripples paint above the sidebar's fill.
        child: Material(type: MaterialType.transparency, child: Row(children: [
          Text('Computers', style: TextStyle(fontSize: kSmall, fontWeight: FontWeight.w600, color: k.muted)),
          const Spacer(),
          PopupMenuButton<Host>(
            tooltip: 'Projects actions',
            enabled: addable.isNotEmpty,
            onSelected: onAdd,
            itemBuilder: (_) => [
              for (final h in addable) PopupMenuItem<Host>(value: h, child: Text(addable.length > 1 ? 'Add project folder on ${h.name}…' : 'Add project folder…')),
            ],
            padding: EdgeInsets.zero,
            style: IconButton.styleFrom(minimumSize: Size(navTrailW(), 44), maximumSize: Size(navTrailW(), 44), alignment: navTrailAlign(), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
            icon: Icon(Icons.more_horiz, size: 16, color: k.muted),
          ),
        ])),
      ),
      for (final h in shown) ...[
        HostHeaderRow(host: h, selected: panelShowsComputer(h), onTap: () => onComputer(h)),
        if (!store.hostFolds.contains(h.id))
          if (fleet.feedFor(h).error != null)
            _OfflineRow(h)
          else
            // The projects sit under their computer: 22 px in, behind a hairline.
            Padding(
              padding: const EdgeInsets.only(left: 22),
              child: DecoratedBox(
                decoration: BoxDecoration(border: Border(left: BorderSide(color: k.divider))),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (final p in fleet.feedFor(h).projects)
                    _ProjectGroup(
                      host: h,
                      project: p,
                      gapAbove: 6,
                      panel: h.id == active ? panelShows.value : null,
                      onPick: () => onPick(h, p.path),
                      onRig: (r, {enlarge}) => onRig(h, p.path, p.name, r, enlarge: enlarge),
                    ),
                ]),
              ),
            ),
      ],
      // An empty list with the menu hidden would be a dead end.
      if (nothing && addable.isNotEmpty)
        NavRow(leading: Icon(Icons.add, size: 16, color: k.ink), label: 'Add project folder', dashed: true, onTap: () => onAdd(addable.first)),
    ]);
  }
}

/// Whether the content panel shows this computer's page.
bool panelShowsComputer(Host h) => panelShows.value == '$computerPanel${h.id}';

/// What an unreachable computer's row says under its name (in the failed red): the reason, Retry.
class _OfflineRow extends StatelessWidget {
  const _OfflineRow(this.host);
  final Host host;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(navSideInset() + navFillInset, 4, navSideInset(), 0),
      child: Row(children: [
        const SizedBox(width: navSlotW),
        Expanded(
          child: Tooltip(
            message: '${host.address}:${host.daemonPort}',
            child: Text("Can't load projects", maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kSmall, color: k.muted)),
          ),
        ),
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(44, 44), foregroundColor: k.accent),
          onPressed: fleet.feedFor(host).refresh,
          child: const Text('Retry'),
        ),
      ]),
    );
  }
}

/// A project's rows in a [Reveal] that opens unless [view] is collapsed. [builder] gets the view to list: the last open one while the
/// rows fold away, since a collapsed view lists nothing.
class _KeptView extends StatefulWidget {
  const _KeptView({required this.view, required this.builder});
  final RigView view;
  final Widget Function(RigView shown) builder;
  @override
  State<_KeptView> createState() => _KeptViewState();
}

class _KeptViewState extends State<_KeptView> {
  RigView _shown = RigView.all;

  @override
  Widget build(BuildContext context) {
    if (widget.view != RigView.collapsed) _shown = widget.view;
    return Reveal(open: widget.view != RigView.collapsed, child: widget.builder(_shown));
  }
}

/// A project: its row (fold chevron, folder, bold name, an amber count when something needs you), then its rigs (the ones that need you
/// first), then the agents and shells running in it outside a rig, level with the rigs: an agent outside a rig is the one
/// that sits directly under the project. Subagents and shells nest under the agent that started them.
class _ProjectGroup extends StatelessWidget {
  const _ProjectGroup(
      {required this.host,
      required this.project,
      this.gapAbove = 6,
      required this.panel,
      required this.onPick,
        required this.onRig});
  final Host host;
  final Project project;

  /// The space above its row: 6 between projects, 5 under the host's usage line so the first lands on the rows' 28 pitch.
  final double gapAbove;
  final String? panel;
  final VoidCallback onPick;
  final void Function(RigWithSeats rig, {String? enlarge}) onRig;

  @override
  Widget build(BuildContext context) {
    final p = project;
    final t = SeatTally(host, p.rigs, p.loose, project: p);
    // The one order (stableOrder): pins, the main agent, then by name; a status shows on the row, never in its place.
    // What runs where: the main checkout's things sit directly under the project, each worktree with something running gets a
    // row of its own (groupByWorktree: names from the path, no git call). A rig is in one place, with all its seats; each
    // group's rows keep the order above.
    final groups = <_WtGroup>[];
    for (final g in groupByWorktree(p)) {
      final rigs = stableOrder<RigWithSeats>([for (final r in g.rigs) if (r.rig.status != 'stopped') r],
          name: (r) => host.rigLabel(r.rig.name));
      final loose = stableOrder<LooseAgent>([...g.loose], name: (a) => a.name);
      if (rigs.isNotEmpty || loose.isNotEmpty || g.shells.isNotEmpty) groups.add(_WtGroup(g.name, rigs, loose, g.shells));
    }
    // The main checkout first, then the worktrees by name: the order does not depend on the feed's.
    groups.sort((a, b) => a.name == null ? (b.name == null ? 0 : -1) : (b.name == null ? 1 : a.name!.compareTo(b.name!)));
    final hasKids = groups.isNotEmpty;
    // A rig shows in the active view while one of its agents runs, a loose agent always (it is listed only while it runs): going
    // idle takes no row away.
    bool rigActive(RigWithSeats r) => r.seats.any(Fleet.seatRunning);
    bool isLooseActive(LooseAgent a) => true;
    final key = Fleet.folderKey(host, p.path);
    final anyActive = groups.any((g) => g.rigs.any(rigActive) || g.loose.any(isLooseActive));
    final view = fleet.viewOf(key, anyActive, start: RigView.all);
    final selected = panel == 'project:${p.path}';
    final onPath = panel != null &&
        (p.rigs.any((r) => _inRig(panel!, r.rig.id)) || p.loose.any((a) => panel == seatPanelKey(a.toSeat())));
    void more() {
      useHost(context, host);
      // Found now: the row is gone by the time Unpin has finished.
      final shell = context.findAncestorStateOfType<_AppShellState>();
      showProjectActions(context, p.path,
          onOpen: onPick,
          view: hasKids ? view : null,
          anyActive: anyActive,
          onView: (v) => fleet.setView(key, v),
          onUnpinned: () => shell?._unpinned(p.path));
    }

    final waiting = t.counts[Status.needsYou] ?? 0;
    final empty = p.nothingHere;
    final shell = context.findAncestorStateOfType<_AppShellState>();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(height: gapAbove),
      _Row(
        level: _Level.project,
        // As on the Rigs home: orange when an agent needs you, green when some work, grey otherwise.
        leading: ProjectTile(p.name, size: 18, gone: empty, host: host, path: p.path),
        label: p.name,
        words: empty ? 'nothing running' : t.words(),
        // A folder with nothing in it stays, greyed, until the x (after a confirm) takes it out of the list.
        gone: empty,
        onRemove: empty
            ? () => removeFolder(context, host, p.path, onRemoved: () => shell?._unpinned(p.path))
            : null,
        // Only what needs you, as an amber number (the canvas's project row is tile and name).
        tally: waiting == 0 ? null : NeedsBadge(waiting),
        view: hasKids ? view : null,
        // The chevron cycles collapsed, active only, all; the long-press list sets one directly.
        onFold: () => fleet.cycle(key, anyActive, start: RigView.all),
        selected: selected,
        onPath: onPath,
        onTap: onPick,
        onMore: more,
        moreButton: false,
      ),
      if (hasKids)
        // The rows fold and unfold in Reveal; folding away they keep the view they had (collapsed itself lists nothing).
        _KeptView(
          view: view,
          builder: (shown) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final g in groups) ..._worktreeLevel(context, g, shown, rigActive, isLooseActive, anyActive),
            if (shown == RigView.active && !anyActive) _noActive(context, 1),
          ]),
        ),
    ]);
  }

  /// One group's rows, directly under the project (level 1), main checkout and worktrees alike (the worktree is a second line on
  /// each row). [view] is the project's: all, active only, or folded.
  List<Widget> _worktreeLevel(BuildContext context, _WtGroup g, RigView view, bool Function(RigWithSeats) rigActive,
      bool Function(LooseAgent) looseActive, bool anyActive) {
    final p = project;
    final name = g.name;
    // Rigs, loose agents and shells sit directly under their project; the worktree each runs in is a second line on its row.
    final showRigs = view == RigView.all ? g.rigs : [for (final r in g.rigs) if (view == RigView.active && rigActive(r)) r];
    final showLoose = view == RigView.all ? g.loose : [for (final a in g.loose) if (view == RigView.active && looseActive(a)) a];
    final showShells = view == RigView.all ? g.shells : const <ProjectShell>[];
    const depth = 1;
    final suffix = name == null ? '' : '@$name';
    Widget rig(RigWithSeats r) => _RigGroup(
        host: host,
        panel: panel,
        rig: r,
        projectName: p.name,
        depth: depth,
        keySuffix: suffix,
        onTiles: () => onRig(r),
        // An agent with a tile opens enlarged in the tiles, as a double click there does, unless the setting is Chat
        // (then its chat); a shell its screen.
        onSeat: (s) => openSeat(context, r.rig.name, s, ({enlarge}) => onRig(r, enlarge: enlarge)));
    final rows = <Widget>[
      for (final r in showRigs) rig(r),
      // Agents outside a rig, level with the rigs.
      for (final a in showLoose) ..._looseRows(context, host, a, p.rigs, panel, depth, p.name),
      // The project's own shells close the list at the team indent, set off from the team's agents above them by a gap.
      if (showShells.isNotEmpty && (showRigs.isNotEmpty || showLoose.isNotEmpty)) const SizedBox(height: 8),
      // Project shells (tmux rp-*): the same row, its process's icon, blue while something runs and grey at the prompt.
      for (final sh in showShells)
        AgentRow(
          depth: depth,
          leadInset: _teamIconInset,
          status: sh.running ? Status.working : Status.idle,
          shellGlyph: shellGlyph(sh.command),
          kind: StatusKind.shell,
          name: host.shellLabel(sh.name),
          wtLine: worktreeName(sh.cwd),
          selected: false,
          onTap: () {
            useHost(context, host);
            openShell(context, sh);
          },
          onMore: () {
            useHost(context, host);
            showShellActions(context, host, sh);
          },
        ),
    ];
    return rows;
  }
}

/// One place of a project and what runs there: the main checkout ([name] null) or a worktree.
class _WtGroup {
  _WtGroup(this.name, this.rigs, this.loose, this.shells);
  final String? name;
  final List<RigWithSeats> rigs;
  final List<LooseAgent> loose;
  final List<ProjectShell> shells;
}


/// An agent outside a rig: its row (its runtime's logo in the state colour, name, age), then the subagents it runs.
List<Widget> _looseRows(BuildContext context, Host host, LooseAgent a, List<RigWithSeats> rigs, String? panel, int depth, String project) => [
      // The rig's sibling: the rig row's depth, its icon where the rig's is. What it runs (subagents, shells) is one in.
      AgentRow(
        depth: depth,
        leadInset: _teamIconInset, // the team's sibling: its icon where the team's grid icon is
        status: Status.of(looseState(host, a)),
        runtime: a.runtime,
        name: a.name,
        // Line 2 is the runtime's word: a loose agent's model is not read from the host. Its tmux session and worktree are the tooltip,
        // so two agents with one chat title can be told apart.
        model: a.runtimeWord,
        modelFull: a.whereLine,
        selected: panel == seatPanelKey(a.toSeat()),
        onTap: () {
          useHost(context, host);
          openLooseAgent(detailNavigator(context), a, rigs);
        },
        onMore: () {
          useHost(context, host);
          showLooseActions(context, a,
              onChat: () => openLooseAgent(detailNavigator(context), a, rigs, chat: true),
              onTerminal: () => detailNavigator(context).push(
                  MaterialPageRoute<void>(builder: (_) => TerminalScreen(target: SeatTarget('no team', a.toSeat())))));
        },
      ),
    ];

/// A running rig: its row (fold chevron, rig icon, name), then its seats. Its seats fold as on the rig screen (the
/// working ones until folded or unfolded). The row opens its tiles, a seat the same tiles with it enlarged.
class _RigGroup extends StatelessWidget {
  const _RigGroup(
      {required this.host,
      required this.panel,
      required this.rig,
      required this.projectName,
      required this.onTiles,
      required this.onSeat,
      this.depth = 1,
      this.keySuffix = ''});
  final Host host;
  final String? panel;
  final RigWithSeats rig;
  final String projectName;

  /// The rig row's level: 1 under a project, 2 under a worktree row.
  final int depth;

  /// Tells a rig's rows apart when it is listed under two worktrees (its fold state is per row).
  final String keySuffix;
  final VoidCallback onTiles;
  final void Function(Seat seat) onSeat;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final r = rig;
    final key = Fleet.rigKey(host, r) + keySuffix;
    final seats = r.seats.where((s) => s.isAgent || s.state != SeatState.stopped).toList();
    // The same order as the Rigs home's card: the main agent, then by name.
    final feed = fleet.feedFor(host);
    // An agent with an ask open to you is listed even where the active-only view hides idle agents: a request is never hidden.
    final listed = fleet.rigSeatsShown(key, seats);
    final shown = stableOrder<Seat>(
        fleet.rigView(key, seats) == RigView.collapsed
            ? listed
            : [...listed, for (final s in seats) if (!listed.contains(s) && openAsksOf(feed, s).isNotEmpty) s],
        name: (s) => s.logicalId,
        main: (s) => s.isMain);
    final view = fleet.rigView(key, seats);
    final name = host.rigLabel(r.rig.name);
    final t = SeatTally(host, [r], const []);
    final selected = panel == 'rig:${r.rig.id}';
    final onPath = panel != null && panel!.startsWith('seat:${r.rig.id}/');
    void more() {
      useHost(context, host);
      showRigActions(context, r.rig, r.seats,
          title: name,
          projectName: projectName,
          onOpen: onTiles,
          onOpenWorktree: worktreeName(r.primaryCwd) == null
              ? null
              : () {
                  final main = mainCheckout(r.primaryCwd!);
                  final project = fleet.feedFor(host).projects.where((q) => q.path == main).firstOrNull ?? Project(path: main);
                  openWorktreeScreen(context, host, project, worktreeName(r.primaryCwd)!);
                },
          view: seats.isEmpty ? null : view,
          anyActive: seats.any(Fleet.seatRunning),
          onView: (v) => fleet.setView(key, v));
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Row(
        level: _Level.rig,
        depth: depth,
        // The rig's top state over all its seats, folded ones too.
        // A seat that failed to launch makes the rig's mark red, folded or not.
        leading: TeamGrid(r, size: 16, feed: fleet.feedFor(host)),
        labelColor: statusInk(rigStatus(r, host), k),
        label: name,
        // Under a worktree row the worktree is the row above, not a chip.
        wtLine: worktreeName(r.primaryCwd),
        // The icon's colour in words (same order); a rig that needs you says so through its count.
        words: t.needs > 0 ? '${t.needs} need you' : rigStatus(r, host).label,
        rigStatus: switch (rigStatus(r, host)) {
          final s && (Status.needsYou || Status.failed || Status.working || Status.shell) => s,
          _ => null,
        },
        view: seats.isEmpty ? null : view,
        onFold: () => fleet.cycleRig(key, seats),
        selected: selected,
        onPath: onPath,
        onTap: onTiles,
        onMore: more,
        moreButton: false,
      ),
      if (view == RigView.active && shown.isEmpty && seats.isNotEmpty) _noActive(context, depth + 1, asAgent: true),
      for (final s in shown) ...[
          // A seat the daemon left out of its last reply (it may be gone) is dimmed, with no status.
          Opacity(opacity: s.held ? 0.55 : 1, child: AgentRow(
            depth: depth + 1,
            leadInset: _teamIconInset + 8, // its icon a step right of the team's grid icon
            status: s.held ? Status.idle : statusOf(s, feed),
            statusWords: s.held ? null : asksSpoken(s, feed),
            runtime: s.runtime,
            name: s.logicalId,
            worktree: seatPlaceChip(s, r.primaryCwd),
            model: s.isAgent ? seatRowLine(s) : null,
            askHint: s.isAgent && s.state == SeatState.needsYou && !s.held ? askLine(s) : null,
            modelFull: s.isAgent ? seatAgentLine(s, effort: true) : null,
            mainMark: MainMarkOfSeat(s),
            selected: panel == seatPanelKey(s),
            onTap: () => onSeat(s),
            onMore: () {
              useHost(context, host);
              // The agent's one ⋯ list, as in its header and its tile; Agent details is the seat sheet.
              showActionRows(context, s.logicalId,
                  seatMenuRows(context, r.rig.name, s, onDetails: () => showSeatSheet(context, r.rig.name, s)));
            },
          )),
        ],
    ]);
  }
}

/// The one muted line under a row in its active-only view when nothing in it is active, so that view is seen and not taken for folded.
Widget _noActive(BuildContext context, int depth, {bool asAgent = false}) => _Row(
    level: _Level.agent,
    depth: depth,
    // Under a rig it reads as the empty list of its agents: its label starts where an agent's name would (their logo's wider gap).
    slot: asAgent ? _slotW + _agentGap - navIconGap : _slotW,
    label: 'No active agents',
    labelColor: Tokens.of(context).muted,
    selected: false,
    onTap: null);

/// One row of the tree, the same everywhere: [depth] levels in, the icon slot (no fold slot: [view] puts a chevron at the right edge, only on
/// project and rig rows), the icon slot, the label, then what sits at the right edge. The guides of the
/// ancestors are drawn behind it, so they run unbroken down the rows.
class _Row extends StatelessWidget {
  const _Row({
    this.level,
    this.depth = 0,
    this.leading,
    this.slot = _slotW,
    this.rigStatus,
    this.wtLine,
    required this.label,
    this.labelColor,
    this.words = '',
    this.tally,
    required this.selected,
    this.onPath = false,
    required this.onTap,
    this.view,
    this.onFold,
    this.foldWords,
    this.foldLeft = false,
    this.onMore,
    this.moreButton = true,
    this.gone = false,
    this.onRemove,
  });
  final _Level? level;
  final int depth;

  final Widget? leading;

  /// The icon slot's width: wider where a label has to start at an agent's name.
  final double slot;

  /// A rig's one mark at the right end: needs you, else working, else none. Agent rows have none: their logo is the state's colour.
  final Status? rigStatus;

  /// The second line: the worktree this row runs in (its glyph and name, muted), from the name's column. Null in the main checkout.
  final String? wtLine;
  final String label;

  /// A greyed row (goneColor): it stands for something that is not there, a folder with nothing running.
  final bool gone;

  /// The x that removes a [gone] row from its list: shown when the row is hovered with a mouse, always for a finger (the caller
  /// confirms). It takes the trailing column the fold chevron would.
  final VoidCallback? onRemove;

  final Color? labelColor;

  /// Said to a screen reader after the label, in place of a visual [tally].
  final String words;



  final Widget? tally;

  /// Null: nothing to fold. Otherwise which children show; the chevron at the right edge calls [onFold].
  final RigView? view;
  final VoidCallback? onFold;

  /// What the chevron says (and the screen reader) when it is not about agents' views: a computer's row, open or folded.
  final String Function(bool open)? foldWords;

  /// The fold chevron before the icon (a team row), not in the trailing column.
  final bool foldLeft;

  final bool selected;

  /// Holds what is selected (a rig or project of the agent on show): a heavier name, without the selected fill.
  final bool onPath;
  final VoidCallback? onTap;

  /// The row's action list: a ⋯ button, a long press and a right click all open it.
  final VoidCallback? onMore;

  /// False: [onMore] is reached by long press and right click only (project and rig rows).
  final bool moreButton;

  Color _fill(Tokens k) => selected ? k.selected : Colors.transparent;

  @override
  Widget build(BuildContext context) => HoverBuilder(builder: _build);

  Widget _build(BuildContext context, bool hovered) {
    final k = Tokens.of(context);
    // A computer's row folds or opens: with a mouse its chevron sits before the icon (the others' is at the right edge).
    final teamBtn = view != null && foldLeft
        ? Semantics(
            button: true,
            label: foldWords!(view != RigView.collapsed),
            onTap: onFold,
            excludeSemantics: true,
            child: Tooltip(
              message: foldWords!(view != RigView.collapsed),
              child: InkWell(
                borderRadius: BorderRadius.circular(kRadius),
                onTap: onFold,
                child: SizedBox(width: 36, height: 28, child: Center(child: FoldChevron(view != RigView.collapsed, size: 16))),
              ),
            ),
          )
        : null;
    final foldBtn = view == null || foldLeft
        ? null
        : Semantics(
                                  button: true,
                                  label: foldWords?.call(view != RigView.collapsed) ?? (level == _Level.rig ? teamViewLabel(label, view!) : viewLabel(label, view!)),
                                  onTap: onFold,
                                  excludeSemantics: true,
                                  child: Tooltip(
                                    message: foldWords?.call(view != RigView.collapsed) ?? (level == _Level.rig ? teamViewLabel(label, view!) : viewLabel(label, view!)),
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(kRadius),
                                      onTap: onFold,
                                      child: Align(
                                        alignment: navTrailAlign(),
                                        child: FoldChevron(view! != RigView.collapsed,
                                            size: foldLeft ? 14 : 16,
                                            // A team's: right when folded, down when open. A project's also slants for 'active only'.
                                            turns: switch (view!) { RigView.collapsed => 0, RigView.active => foldLeft ? 0.25 : 0.125, RigView.all => 0.25 }),
                                      ),
                                    ),
                                  ),
                                );
    final said = [
      if (words.isNotEmpty) words,
    ].join(', ');
    final onTap = this.onTap;
    final twoLines = wtLine != null;
    const labelGap = navIconGap;
    // The ⋯ and the chevron's hit area: taller than the name line, centred on it.
    final tapH = _mouse() ? 28.0 : 44.0;
    final trailW = _mouse() || view != null || onRemove != null ? navTrailW() : 28.0;
    // A rig's mark, at the row's right end: in the trailing column, where the ⋯ takes its place under the pointer.
    final mark = rigStatus == null ? null : ExcludeSemantics(child: StatusShape(rigStatus!, size: 12));
    // The selected row keeps its ⋯ in the column, so its mark sits beside it.
    final markInColumn = mark != null && view == null && onRemove == null && !(selected && onMore != null && moreButton && _mouse());
    final row = Semantics(
      selected: selected,
      button: onTap != null,
      label: said.isEmpty ? null : '$label, $said',
      child: Material(
        color: _fill(k),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kRadius),
          side: BorderSide.none,
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(kRadius),
          onTap: onTap,
          onLongPress: onMore,
          onSecondaryTap: onMore,
          child: CustomPaint(
          painter: NavGuides(depth, k.border),
            child: Padding(
              // One line: 7 above and below with a mouse; with a second line (context bar, worktree) 4. A finger's row stays 48.
              padding: EdgeInsets.fromLTRB(navFillInset + depth * _indent, navRowTop(twoLines: twoLines), navFillInset,
                  !_mouse() ? 0 : (twoLines ? 4 : 7)),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: _mouse() ? 0 : 48 - navRowTop(twoLines: twoLines)),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  // The first line: everything on it is centred on the name line (y 16 plain, 13 with a second line).
                  SizedBox(
                    height: navNameLineH,
                    child: LayoutBuilder(builder: (context, line) => Row(children: [
                      // The icon and the gap; the fold chevron, where there is one, is at the right edge.
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        SizedBox(
                            width: slot,
                            child: Center(
                                child: teamBtn != null
                                    ? Row(mainAxisSize: MainAxisSize.min, children: [SizedBox(width: _hostIconInset, height: 28, child: teamBtn), if (leading != null) leading!])
                                    : leading)),
                        const SizedBox(width: labelGap),
                      ]),
                      Expanded(
                        child: Row(children: [
                          Flexible(
                            child: Text(label,
                                style: _labelStyle(context, level, color: labelColor, strong: onPath || selected)
                                    .copyWith(color: gone ? goneColor(k) : (level == _Level.rig ? labelColor : null)),
                                overflow: TextOverflow.ellipsis),
                          ),
                        ]),
                      ),
                      if (mark != null && !markInColumn) Padding(padding: const EdgeInsets.only(left: 6), child: mark),
                      if (tally != null) ExcludeSemantics(child: Padding(padding: const EdgeInsets.only(left: 6), child: tally)),
                      // The one trailing column (24 with a mouse, 44 for a finger): the fold chevron, or the ⋯ with a mouse (shown on
                      // hover or when selected, its room kept; a finger long-presses the row). Counts and ages end at its left edge.
                      SizedBox(
                          width: trailW,
                          child: OverflowBox(
                            minHeight: 0,
                            maxHeight: tapH,
                            child: SizedBox(
                              width: trailW,
                              height: tapH,
                              child: view != null && !foldLeft
                                  ? foldBtn
                                  : onRemove != null
                                      ? Opacity(
                                          opacity: hovered || selected || !_mouse() ? 1 : 0,
                                          child: IgnorePointer(
                                              ignoring: _mouse() && !(hovered || selected),
                                              child: RemoveX(tooltip: 'Remove $label from the list', onPressed: onRemove, width: navTrailW(), height: tapH, alignment: navTrailAlign())))
                                  : (onMore != null && moreButton && _mouse())
                                      ? Stack(alignment: Alignment.center, children: [
                                          if (markInColumn) Opacity(opacity: hovered ? 0 : 1, alwaysIncludeSemantics: true, child: mark),
                                          Opacity(
                                          opacity: hovered || selected ? 1 : 0,
                                          child: IgnorePointer(
                                            ignoring: !(hovered || selected),
                                            child: Center(
                                              child: IconButton(
                                                tooltip: 'Actions for $label',
                                                padding: EdgeInsets.zero,
                                                constraints: BoxConstraints.tightFor(width: navTrailW(), height: tapH),
                                                style: IconButton.styleFrom(minimumSize: Size(navTrailW(), tapH), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                                                onPressed: onMore,
                                                icon: Icon(Icons.more_horiz, size: 16, color: k.muted),
                                              ),
                                            ),
                                          ),
                                        )])
                                      : markInColumn
                                          ? Align(alignment: navTrailAlign(), child: mark)
                                          : null,
                            ),
                          ),
                        ),
                    ])),
                  ),
                  // The second line, from the name's column: the worktree (its glyph, 4, its name; mono 11, muted, one line, ending where the
                  // counts do) with the context's percent at its right end when the seat has one.
                  if (wtLine != null)
                    SizedBox(
                      height: navSecondLineH,
                      child: Padding(
                        padding: EdgeInsets.only(left: slot + labelGap, right: trailW),
                        child: Row(children: [
                          Expanded(
                            child: Row(children: [
                              AppIcon(AppIconKind.worktree, size: 12, color: k.muted),
                              const SizedBox(width: 4),
                              Flexible(child: Text(wtLine!, style: mono(context, size: 11, color: k.muted), maxLines: 1, overflow: TextOverflow.ellipsis)),
                            ]),
                          ),
                        ]),
                      ),
                    ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
    return Padding(padding: EdgeInsets.symmetric(horizontal: _sideInset), child: row);
  }
}

/// A small mark on the phone's left edge, a drag or a tap on which opens the drawer; the edge swipe elsewhere goes back.
class _DrawerLip extends StatelessWidget {
  const _DrawerLip({required this.open});
  final VoidCallback open;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    var dragged = 0.0;
    return Positioned.fill(
      child: Align(
        alignment: const Alignment(-1, -0.2),
        child: SizedBox(
          key: const ValueKey('drawer-lip'),
          width: 44,
          height: 64,
          child: Semantics(
        button: true,
        label: 'Open menu',
        onTap: open,
        child: ExcludeSemantics(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: open,
            onHorizontalDragStart: (_) => dragged = 0,
            onHorizontalDragUpdate: (d) {
              dragged += d.delta.dx;
              if (dragged > 12) {
                dragged = double.negativeInfinity;
                open();
              }
            },
            child: Align(
                alignment: Alignment.centerLeft,
                child: Container(
                    width: 6,
                    height: 52,
                    margin: const EdgeInsets.only(left: 2),
                    decoration: BoxDecoration(color: k.faint, borderRadius: const BorderRadius.horizontal(right: Radius.circular(3))))),
          ),
        ),
          ),
        ),
      ),
    );
  }
}
