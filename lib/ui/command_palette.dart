import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/fleet.dart';
import '../data/git_status.dart' show GitStatus;
import '../ssh/ssh_exec.dart';
import '../data/projects.dart' show shQuote;
import 'project_files.dart' show openProjectFile;
import '../main.dart';
import '../models.dart';
import 'action_rows.dart';
import '../terminal/transport.dart' show SeatTarget;
import 'chat_screen.dart' show ChatScreen;
import 'desktop_shell.dart' show detailNavigator, panelShows, seatPanelKey;
import 'loose_agent_screen.dart' show looseActionRows;
import 'needs_you_banner.dart' show seatScreenRoutes;
import 'terminal_screen.dart' show TerminalScreen;
import 'host_actions.dart';
import 'project_actions.dart';
import 'rig/rig_actions.dart';
import 'rig/seat_actions.dart';
import 'theme.dart';

/// One line of the palette: what it does, under which heading.
class PaletteCommand {
  const PaletteCommand(this.group, this.label, this.icon, this.run, {this.detail, this.danger = false});
  final String group;
  final String label;
  final String? detail;
  final IconData icon;
  final VoidCallback run;
  final bool danger;
}

/// An action list's rows as palette lines: the same rows the ⋯ sheet shows, so a new action shows up in both.
List<PaletteCommand> commandsFromRows(String group, ActionRows rows) => [
      for (final (icon, label, detail, run) in rows.items)
        if (run != null) PaletteCommand(group, label, icon, run, detail: detail),
      for (final (label, icon, run) in rows.danger) PaletteCommand(group, label, icon, run, danger: true),
    ];

/// Everything ⌘⇧P offers: the actions of what the panel shows (a seat, a rig or a project: the very lists their ⋯
/// opens), each host's list, then where to go. The shell passes how it opens things.
List<PaletteCommand> paletteCommands(
  BuildContext context, {
  required VoidCallback onInbox,
  required VoidCallback onSettings,
  required void Function(Host host, String path) onProject,
  required void Function(Host host, Project project, RigWithSeats rig) onRig,
  required void Function(Host host, Project project, RigWithSeats rig, Seat seat) onSeat,
  required void Function(Host host, Project project, LooseAgent agent) onLoose,
}) {
  final store = AppScope.read(context);
  final shown = panelShows.value;
  final out = <PaletteCommand>[];
  final hosts = store.hosts;
  // The selection's own list first. Its screens read the active host, so only the active host's objects qualify.
  final active = store.active;
  if (active != null && shown != null) {
    final feed = fleet.feedFor(active);
    Future<void> refresh() => feed.refresh();
    // A kill or remove of the seat on show: its chat or terminal leaves the panel, as the sheet's onGone does.
    // Only a chat or terminal leaves: tiles with the seat enlarged stay.
    void leave() {
      final nav = detailNavigator(context);
      Route<dynamic>? top;
      nav.popUntil((r) {
        top = r;
        return true;
      });
      if (top != null && seatScreenRoutes.contains(top) && nav.canPop()) nav.pop(); // never the panel root
    }
    for (final p in feed.projects) {
      if (shown == 'project:${p.path}') {
        out.addAll(commandsFromRows('Project · ${p.name}', projectActionRows(context, p.path)));
      }
      for (final r in p.rigs) {
        if (shown == 'rig:${r.rig.id}') {
          out.addAll(commandsFromRows(
              'Rig · ${active.rigLabel(r.rig.name)}', rigActionRows(context, r.rig, r.seats, projectName: p.name)));
        }
        for (final s in r.seats) {
          if (shown == 'seat:${s.rigId}/${s.logicalId}') {
            out.addAll(commandsFromRows(
                'Seat · ${s.logicalId}', seatMenuRows(context, r.rig.name, s, onRefresh: refresh, onGone: leave)));
          }
        }
      }
      for (final a in p.loose) {
        final s = a.toSeat();
        if (shown == 'seat:${s.rigId}/${s.logicalId}') {
          final nav = detailNavigator(context);
          out.addAll(commandsFromRows(
              'Agent · ${a.name}',
              looseActionRows(context, a,
                  onChat: () => nav.push(MaterialPageRoute(
                      builder: (_) => ChatScreen(rigName: 'no rig', seat: s, loose: a, rigs: feed.rigs, asChat: true))),
                  onTerminal: () => nav.push(MaterialPageRoute(
                      builder: (_) => TerminalScreen(target: SeatTarget('no rig', s)))),
                  onRenamed: refresh,
                  onKilled: leave)));
        }
      }
    }
  }
  for (final h in hosts) {
    // Named by the host here: the palette lists one Rescan per host, and the host's own sheet has its name as title.
    for (final c in commandsFromRows('Host', hostActionRows(h))) {
      out.add(PaletteCommand(c.group, '${c.label} ${h.name}', c.icon, c.run, detail: c.detail, danger: c.danger));
    }
  }
  out.add(PaletteCommand('Go to', 'Inbox', Icons.inbox_outlined, onInbox));
  out.add(PaletteCommand('Go to', 'Hosts and settings', Icons.settings_outlined, onSettings));
  for (final h in hosts) {
    final feed = fleet.feedFor(h);
    for (final p in feed.projects) {
      out.add(PaletteCommand('Go to', p.name, Icons.folder_outlined, () => onProject(h, p.path),
          detail: hosts.length > 1 ? h.name : null));
      for (final r in p.rigs) {
        if (r.rig.status == 'stopped') continue;
        out.add(PaletteCommand('Go to', h.rigLabel(r.rig.name), Icons.grid_view_outlined, () => onRig(h, p, r),
            detail: '${p.name} · rig'));
      }
    }
  }
  // Every agent, on every host: a running rig's seats (those the sidebar lists), then the agents outside a rig.
  for (final h in hosts) {
    final where = hosts.length > 1 ? ' · ${h.name}' : '';
    for (final p in fleet.feedFor(h).projects) {
      for (final r in p.rigs) {
        if (r.rig.status == 'stopped') continue;
        for (final s in r.seats) {
          if (!s.isAgent && s.state == SeatState.stopped) continue;
          out.add(PaletteCommand('Session', s.logicalId, Icons.smart_toy_outlined, () => onSeat(h, p, r, s),
              detail: '${h.rigLabel(r.rig.name)} · ${p.name}$where'));
        }
      }
      for (final a in p.loose) {
        out.add(PaletteCommand('Agent', a.name, Icons.smart_toy_outlined, () => onLoose(h, p, a), detail: '${p.name}$where'));
      }
    }
  }
  return out;
}

/// The project the panel shows, or the project of the rig or agent it shows, on [host] (the active one); null for
/// anything else.
String? shownProjectPath(Host host) {
  final shown = panelShows.value;
  if (shown == null) return null;
  for (final p in fleet.feedFor(host).projects) {
    if (shown == 'project:${p.path}' ||
        p.rigs.any((r) => shown == 'rig:${r.rig.id}' || shown.startsWith('seat:${r.rig.id}/')) ||
        p.loose.any((a) => shown == seatPanelKey(a.toSeat()))) {
      return p.path;
    }
  }
  return null;
}

/// Most file lines the palette takes from one project.
const maxPaletteFiles = 5000;

/// The files of project [path] on [host] as palette lines: `git ls-files`, or a bounded `find` outside git. Each
/// opens as from the project's Files list (its diff when changed).
Future<List<PaletteCommand>> projectFileCommands(BuildContext pane, Host host, String path) async {
  final ssh = await SshExec.connect(host);
  var keep = false;
  try {
    final root = await ssh.resolve(path);
    final dir = shQuote(root);
    final out = await ssh.run('cd $dir && if git rev-parse --is-inside-work-tree >/dev/null 2>&1; '
        'then git ls-files; else find . -maxdepth 6 -type f -not -path "*/.*" 2>/dev/null | sed "s|^\\./||"; fi '
        '| head -n $maxPaletteFiles');
    // Git status decides diff or read-only when a file is picked; it asks gh too, so it is not waited on here.
    final git = ssh.gitStatus(root).then<GitStatus?>((g) => g, onError: (_) => null);
    keep = true;
    git.whenComplete(ssh.close);
    return [
      for (final rel in out.split('\n'))
        if (rel.isNotEmpty)
          PaletteCommand('File', rel.split('/').last, Icons.description_outlined,
              () async {
                final g = await git;
                if (pane.mounted) openProjectFile(pane, '$root/$rel', g);
              },
              detail: rel),
    ];
  } finally {
    if (!keep) ssh.close();
  }
}

/// How well [query] fuzzily matches [text]: null unless the query's characters all appear in it in order; higher
/// when they run together and start words.
int? fuzzyScore(String query, String text) {
  final q = query.toLowerCase(), t = text.toLowerCase();
  if (q.isEmpty) return 0;
  if (q.length > t.length) return null;
  const none = -1 << 30;
  bool startsWord(int j) {
    if (j == 0) return true;
    final before = text[j - 1], c = text[j];
    if (!RegExp(r'[A-Za-z0-9]').hasMatch(before)) return true;
    return c != c.toLowerCase() && before == before.toLowerCase(); // camelCase
  }

  // best[j]: the best score with the query so far ending on text[j].
  var best = List.filled(t.length, none);
  for (var i = 0; i < q.length; i++) {
    final next = List.filled(t.length, none);
    var before = none; // the best of best[0 .. j-2]
    for (var j = 0; j < t.length; j++) {
      if (j >= 2) before = before > best[j - 2] ? before : best[j - 2];
      if (t[j] != q[i]) continue;
      final hit = 1 + (startsWord(j) ? 8 : 0);
      if (i == 0) {
        next[j] = hit - (j > 0 ? 1 : 0);
      } else {
        final run = j > 0 && best[j - 1] != none ? best[j - 1] + 8 : none;
        final gap = before == none ? none : before - 1;
        final from = run > gap ? run : gap;
        if (from != none) next[j] = from + hit;
      }
    }
    best = next;
  }
  final top = best.reduce((a, b) => a > b ? a : b);
  return top == none ? null : top;
}

/// How well [c] matches [query]: each word fuzzily in the label (counted higher), detail or group; null when a word
/// matches none.
int? paletteScore(PaletteCommand c, String query) {
  var total = 0;
  for (final w in query.split(RegExp(r'\s+')).where((w) => w.isNotEmpty)) {
    final scores = [
      if (fuzzyScore(w, c.label) case final s?) s + 10,
      if (fuzzyScore(w, c.detail ?? '') case final s?) s,
      if (fuzzyScore(w, c.group) case final s?) s,
    ];
    if (scores.isEmpty) return null;
    total += scores.reduce(max);
  }
  return total;
}

/// [commands] that match [query], best first; ties keep their order (all of them, for an empty query).
List<PaletteCommand> paletteRank(List<PaletteCommand> commands, String query) {
  final scored = [
    for (final (i, c) in commands.indexed)
      if (paletteScore(c, query) case final s?) (s, i, c),
  ]..sort((a, b) => a.$1 != b.$1 ? b.$1 - a.$1 : a.$2 - b.$2);
  return [for (final (_, _, c) in scored) c];
}

/// The palette: a filter box over a list; ↑↓ (or Ctrl-N/P) move, ⏎ runs, Esc closes. A command runs after the palette
/// has closed. [files] join the list when they arrive.
Future<void> showCommandPalette(BuildContext context, List<PaletteCommand> commands, {Future<List<PaletteCommand>>? files}) async {
  final pick = await showDialog<PaletteCommand>(
    context: context,
    builder: (_) => _Palette(commands, files),
  );
  if (pick != null && context.mounted) pick.run();
}

class _Palette extends StatefulWidget {
  const _Palette(this.commands, this.files);
  final List<PaletteCommand> commands;
  final Future<List<PaletteCommand>>? files;
  @override
  State<_Palette> createState() => _PaletteState();
}

/// One line's height: a fixed extent, so the selection can be scrolled to without building every line.
const _lineH = 34.0;

class _PaletteState extends State<_Palette> {
  final _query = TextEditingController();
  final _scroll = ScrollController();
  int _at = 0;
  List<PaletteCommand> _files = const [];

  /// The one muted line under the list while files load, or why they didn't.
  String? _note;
  late List<PaletteCommand> _shown = paletteRank(widget.commands, '');

  @override
  void initState() {
    super.initState();
    final files = widget.files;
    if (files == null) return;
    _note = 'Loading files…';
    files.then((f) {
      if (!mounted) return;
      setState(() {
        _files = f;
        _note = f.isEmpty ? 'No files listed in this project.' : null;
        _filter(keepAt: true);
      });
    }, onError: (Object e) {
      if (mounted) setState(() => _note = 'Files not listed: SSH failed ($e).');
    });
  }

  @override
  void dispose() {
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _filter({bool keepAt = false}) {
    final picked = keepAt && _at < _shown.length ? _shown[_at] : null;
    _shown = paletteRank([...widget.commands, ..._files], _query.text);
    final kept = picked == null ? -1 : _shown.indexOf(picked);
    _at = kept < 0 ? 0 : kept;
  }

  void _move(int by) {
    final n = _shown.length;
    if (n == 0) return;
    setState(() => _at = (_at + by + n) % n);
    // Keep the selected line in view: scroll just enough.
    if (!_scroll.hasClients) return;
    final view = _scroll.position.viewportDimension, top = _at * _lineH;
    if (top < _scroll.offset) {
      _scroll.jumpTo(top);
    } else if (top + _lineH > _scroll.offset + view) {
      _scroll.jumpTo(top + _lineH - view);
    }
  }

  void _run() {
    if (_at < _shown.length) Navigator.of(context).pop(_shown[_at]);
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final shown = _shown;
    final at = shown.isEmpty ? 0 : _at.clamp(0, shown.length - 1);
    final note = _note;
    return Align(
      alignment: const Alignment(0, -0.6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 460),
        child: Material(
          key: const ValueKey('command palette'),
          color: k.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius), side: BorderSide(color: k.border)),
          clipBehavior: Clip.antiAlias,
          // Above the field's own keys: the field leaves ↑↓ alone, but Enter must run the selection from the keyboard too.
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
              const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
              const SingleActivator(LogicalKeyboardKey.keyN, control: true): () => _move(1),
              const SingleActivator(LogicalKeyboardKey.keyP, control: true): () => _move(-1),
              const SingleActivator(LogicalKeyboardKey.enter): _run,
              const SingleActivator(LogicalKeyboardKey.numpadEnter): _run,
            },
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.all(10),
                child: TextField(
                  controller: _query,
                  autofocus: true,
                  onChanged: (_) => setState(_filter),
                  onSubmitted: (_) => _run(),
                  decoration: const InputDecoration(hintText: 'Type a command…', isDense: true),
                ),
              ),
              Divider(height: 1, color: k.divider),
              if (shown.isEmpty && note == null)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text('Nothing matches.', style: TextStyle(color: k.muted)),
                ),
              if (shown.isNotEmpty)
                Flexible(
                  child: ListView.builder(
                    controller: _scroll,
                    shrinkWrap: true,
                    itemExtent: _lineH,
                    itemCount: shown.length,
                    itemBuilder: (context, i) {
                      final c = shown[i];
                      final detail = c.detail;
                      return Semantics(
                        button: true,
                        selected: i == at,
                        label: '${c.group}: ${c.label}',
                        onTap: () => Navigator.of(context).pop(c),
                        excludeSemantics: true,
                        // The mouse selects only when it moves, so a line scrolled under a still pointer doesn't take the
                        // keyboard's selection; no hover tint either, so one line is ever lit.
                        child: MouseRegion(
                          onHover: (_) => i == _at ? null : setState(() => _at = i),
                          child: InkWell(
                            onTap: () => Navigator.of(context).pop(c),
                            hoverColor: Colors.transparent,
                            child: Container(
                              key: ValueKey('palette line $i'),
                              color: i == at ? k.fill : null,
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              child: Row(children: [
                                Icon(c.icon, size: 16, color: c.danger ? k.removed : k.muted),
                                const SizedBox(width: 10),
                                Flexible(
                                  child: Text(c.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 13, color: c.danger ? k.removed : k.ink)),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(detail ?? '',
                                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: k.muted)),
                                ),
                                const SizedBox(width: 10),
                                Text(c.group, style: TextStyle(fontSize: 12, color: k.muted)),
                              ]),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              if (note != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Text(note, style: TextStyle(fontSize: 12, color: k.muted)),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}
