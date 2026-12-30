import 'dart:async' show TimeoutException;
import 'dart:io' show SocketException;
import 'dart:math' show max, min;

import 'package:dartssh2/dartssh2.dart' show SSHAuthError, SSHSocketError;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/fleet.dart';
import '../data/fuzzy.dart';
import '../data/git_status.dart' show GitStatus;
import '../api/openrig_client.dart' show OpenRigException;
import '../ssh/host_keys.dart' show HostKeyChangedException;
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
  VoidCallback? onNews,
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
              'Team · ${active.rigLabel(r.rig.name)}', rigActionRows(context, r.rig, r.seats, projectName: p.name)));
        }
        for (final s in r.seats) {
          if (shown == 'seat:${s.rigId}/${s.logicalId}') {
            out.addAll(commandsFromRows(
                'Agent · ${s.logicalId}', seatMenuRows(context, r.rig.name, s, onRefresh: refresh, onGone: leave)));
          }
        }
      }
      for (final a in p.loose) {
        final s = a.toSeat();
        if (shown == seatPanelKey(s)) {
          final nav = detailNavigator(context);
          out.addAll(commandsFromRows(
              'Agent · ${a.name}',
              looseActionRows(context, a,
                  onChat: () => nav.push(MaterialPageRoute(
                      builder: (_) => ChatScreen(rigName: 'no team', seat: s, loose: a, rigs: feed.rigs, asChat: true))),
                  onTerminal: () => nav.push(MaterialPageRoute(
                      builder: (_) => TerminalScreen(target: SeatTarget('no team', s)))),
                  onRenamed: refresh,
                  onKilled: leave)));
        }
      }
    }
  }
  for (final h in hosts) {
    // Named by the host here: the palette lists one Rescan per host, and the host's own sheet has its name as title.
    for (final c in commandsFromRows('Computer', hostActionRows(h))) {
      out.add(PaletteCommand(c.group, '${c.label} ${h.name}', c.icon, c.run, detail: c.detail, danger: c.danger));
    }
  }
  out.add(PaletteCommand('Go to', 'Needs you', Icons.inbox_outlined, onInbox));
  if (onNews != null) out.add(PaletteCommand('Go to', 'News', Icons.article_outlined, onNews));
  out.add(PaletteCommand('Go to', 'Computers and settings', Icons.settings_outlined, onSettings));
  for (final h in hosts) {
    final feed = fleet.feedFor(h);
    for (final p in feed.projects) {
      out.add(PaletteCommand('Go to', p.name, Icons.folder_outlined, () => onProject(h, p.path),
          detail: hosts.length > 1 ? h.name : null));
      for (final r in p.rigs) {
        if (r.rig.status == 'stopped') continue;
        out.add(PaletteCommand('Go to', h.rigLabel(r.rig.name), Icons.grid_view_outlined, () => onRig(h, p, r),
            detail: '${p.name} · team'));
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

/// Most file lines the palette takes from one project, and the most bytes of listing it reads for them.
const maxPaletteFiles = 5000, _maxListBytes = 1 << 20;
const _listFailed = '@@pocketrig-list-failed';

/// Why a project's files couldn't be listed, in a line the palette shows.
class FileListFailed implements Exception {
  FileListFailed(this.why);
  final String why;
  @override
  String toString() => why;
}

/// What an SSH failure says in the palette: what happened, in a sentence, for the kinds that are told apart by type.
/// A changed host key is named: it is a security question with its own fix (trust the key in Hosts), not an outage.
String sshFailureLine(String host, Object e) => switch (e) {
      HostKeyChangedException() => "Files not listed: $host's SSH host key changed.",
      // The app's own sentences ("No SSH key saved for X. Add one in Hosts.", "Lost the SSH connection to X."): kept, as
      // they say what to do. The palette's calls (connect, resolve, run) raise no remote text as one (_git does).
      OpenRigException(:final message) => 'Files not listed: $message',
      SSHAuthError() => 'Files not listed: $host refused the SSH login.',
      TimeoutException() => "Files not listed: $host didn't answer over SSH in time.",
      SocketException() || SSHSocketError() => "Files not listed: couldn't reach $host over SSH.",
      _ => 'Files not listed: SSH to $host failed.',
    };

/// The files of project [path] on [host] as palette lines: `git ls-files`, or a bounded `find` outside git. Names
/// come NUL-separated, so quotes, tabs, newlines and non-ASCII arrive as they are. Each opens as from the project's
/// Files list (its diff when changed); git status is read only then, without gh.
Future<List<PaletteCommand>> projectFileCommands(BuildContext pane, Host host, String path) async {
  final (String, String) listing;
  try {
    listing = await SshExec.use(host, (ssh) async {
    final root = await ssh.resolve(path);
    // A missing folder resolves to '', and `cd ''` stays in the login folder: that is not the project.
    if (!root.startsWith('/')) throw FileListFailed('Files not listed: the folder $path is missing.');
    return (
      root,
      await ssh.run('cd ${shQuote(root)} && { if git rev-parse --is-inside-work-tree >/dev/null 2>&1; '
          'then git ls-files -z || echo $_listFailed; '
          'else find . -maxdepth 6 -type f -not -path "*/.*" -print0 2>/dev/null; fi; } | head -c $_maxListBytes'),
    );
    });
  } on FileListFailed {
    rethrow;
  } catch (e) {
    // The person gets a sentence; the exception's own text ("SocketException: …") goes to the log.
    debugPrint('palette files of $path on ${host.name}: $e');
    throw FileListFailed(sshFailureLine(host.name, e));
  }
  final (root, out) = listing;
  final names = out.split('\u0000');
  // The last piece is cut by the byte cap, or the failure line, or the empty string after the last NUL.
  names.removeLast();
  if (names.isEmpty && out.contains(_listFailed)) throw FileListFailed('Files not listed: git ls-files failed.');
  return [
    for (final name in names.take(maxPaletteFiles))
      if (name.isNotEmpty)
        if (name.startsWith('./') ? name.substring(2) : name case final rel)
          PaletteCommand('File', rel.split('/').last, Icons.description_outlined, () async {
            final git = await SshExec.use(host, (ssh) async => GitStatus.parse(await ssh.runLogin(GitStatus.script(shQuote(root), pr: false))))
                .timeout(const Duration(seconds: 5))
                .then<GitStatus?>((g) => g, onError: (_) => null); // no status: read-only, as the Files list without git
            if (pane.mounted) openProjectFile(pane, '$root/$rel', git);
          }, detail: rel.contains('/') ? rel : null),
  ];
}

/// How well [c] matches [query]: each word fuzzily in the label (counted higher), detail or group; null when a word
/// matches none.
int? paletteScore(PaletteCommand c, String query) => _score(c, _words(query));

List<String> _words(String query) => query.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();

int? _score(PaletteCommand c, List<String> words) {
  var total = 0;
  for (final w in words) {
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
  final words = _words(query);
  final scored = [
    for (final (i, c) in commands.indexed)
      if (_score(c, words) case final s?) (s, i, c),
  ]..sort((a, b) => a.$1 != b.$1 ? b.$1 - a.$1 : a.$2 - b.$2);
  return [for (final (_, _, c) in scored) c];
}

/// The palette: a filter box over a list; ↑↓ (or Ctrl-N/P) move, ⏎ runs, Esc closes. A command runs after the palette
/// has closed. [files] join the list when they arrive.
Future<void> showCommandPalette(BuildContext context, List<PaletteCommand> commands, {Future<List<PaletteCommand>>? files}) async {
  // The palette listens from its first frame; an error before that is still its to show, not an unhandled one.
  files?.ignore();
  // A short fade and a 0.97 > 1 scale, 150 in and 120 out on the app's ease-out: it opens and closes from the keyboard, often, so it is
  // quicker than a sheet. None with reduced motion.
  final pick = await Navigator.of(context, rootNavigator: true).push<PaletteCommand>(_PaletteRoute(
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    inDuration: motionOf(context, const Duration(milliseconds: 150)),
    outDuration: motionOf(context, kMotionFlip),
    commands: commands,
    files: files,
  ));
  if (pick != null && context.mounted) pick.run();
}

/// The palette's route: a dialog that fades and scales in, and out a little faster.
class _PaletteRoute extends RawDialogRoute<PaletteCommand> {
  _PaletteRoute({required String barrierLabel, required this.inDuration, required this.outDuration, required List<PaletteCommand> commands, Future<List<PaletteCommand>>? files})
      : super(
          barrierDismissible: true,
          barrierLabel: barrierLabel,
          barrierColor: Colors.black54,
          transitionDuration: inDuration,
          pageBuilder: (_, __, ___) => SafeArea(child: _Palette(commands, files)),
          transitionBuilder: (context, animation, _, child) {
            final eased = CurvedAnimation(parent: animation, curve: kEaseOut, reverseCurve: kEaseOut.flipped);
            return FadeTransition(
                opacity: eased, child: ScaleTransition(scale: Tween<double>(begin: .97, end: 1).animate(eased), child: child));
          },
        );
  final Duration inDuration, outDuration;

  @override
  Duration get reverseTransitionDuration => outDuration;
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

/// The widest a label gets (about 60% of a line) before it ellipsizes, so its detail and group keep room.
const _labelMaxW = 280.0;

/// The palette's selected line: its surface a step toward the ink, seen in light and dark alike.
Color selectionFill(Tokens k) => Color.lerp(k.surface, k.ink, 0.12)!;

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
      if (mounted) setState(() => _note = e is FileListFailed ? '$e' : 'Files not listed: something went wrong.');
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
    // The list changed under the scroll offset: bring the selection back into view once it is laid out.
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _reveal() : null);
  }

  void _move(int by) {
    final n = _shown.length;
    if (n == 0) return;
    setState(() => _at = (_at + by + n) % n);
    _reveal();
  }

  /// Scrolls just enough to show the selected line.
  void _reveal() {
    if (!_scroll.hasClients) return;
    final view = _scroll.position.viewportDimension, top = _at * _lineH;
    if (top < _scroll.offset) {
      _scroll.jumpTo(top);
    } else if (top + _lineH > _scroll.offset + view) {
      _scroll.jumpTo(top + _lineH - view);
    }
  }

  /// Set once a line is picked: a hardware Enter is handled by the shortcut, and should the field still submit, that
  /// second call must not pop the screen under the palette.
  bool _picked = false;

  void _run() {
    if (_picked || _at >= _shown.length) return;
    _picked = true;
    Navigator.of(context).pop(_shown[_at]);
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final shown = _shown;
    final at = shown.isEmpty ? 0 : _at.clamp(0, shown.length - 1);
    final note = _note;
    // The selected line: the surface tinted toward the ink, outlined as the sidebar's selected row. k.fill is a shade
    // off the palette's surface in dark (2F343E on 2E343E), where the keyboard's place couldn't be seen.
    final selected = selectionFill(k);
    Widget noteLine(String text) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Align(alignment: Alignment.centerLeft, child: Text(text, style: TextStyle(fontSize: kSmall, color: k.muted))),
        );
    // The top edge stays put as the list grows and shrinks, so the field doesn't move while typing.
    final window = MediaQuery.sizeOf(context).height, top = window * 0.12;
    return Align(
      alignment: Alignment.topCenter,
      child: Container(
        margin: EdgeInsets.only(top: top),
        constraints: BoxConstraints(maxWidth: kDialogWidth, maxHeight: min(460, window - top - 16)),
        child: Material(
          key: const ValueKey('command palette'),
          color: k.surface,
          shape: RoundedRectangleBorder(side: BorderSide(color: k.border), borderRadius: BorderRadius.circular(kDialogRadius)),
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
              if (shown.isEmpty) noteLine('Nothing matches.'),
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
                              margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                              // Every line has the 1 px border (clear unless selected), so the selected one's content
                              // doesn't shift; 4 + 1 + 7 keeps the content at the 12 px inset.
                              padding: const EdgeInsets.symmetric(horizontal: 7),
                              decoration: BoxDecoration(
                                  color: i == at ? selected : null,
                                  border: Border.all(color: i == at ? k.border : Colors.transparent),
                                  borderRadius: BorderRadius.circular(kRadius)),
                              // Label, its muted detail, then the group flush right: the label takes its own width (up to
                              // a cap, then ellipsis), the detail the rest, so every line's group lands on one edge.
                              // The label and the group are capped by the line's width (so they fit at the 380 px
                              // minimum window too) and the detail takes what is left: never Flexible beside
                              // Expanded, which splits the space and strands the group mid-row.
                              child: LayoutBuilder(
                               builder: (context, box) => Row(children: [
                                Icon(c.icon, size: 16, color: c.danger ? k.kill : k.muted),
                                const SizedBox(width: 10),
                                ConstrainedBox(
                                  constraints: BoxConstraints(maxWidth: min(_labelMaxW, box.maxWidth * 0.45)),
                                  child: Text(c.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: kText, color: c.danger ? k.kill : k.ink)),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(detail ?? '',
                                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kSmall, color: k.muted)),
                                ),
                                const SizedBox(width: 10),
                                ConstrainedBox(
                                  constraints: BoxConstraints(maxWidth: box.maxWidth * 0.3),
                                  child: Text(c.group,
                                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kSmall, color: k.muted)),
                                ),
                              ]),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              if (note != null) noteLine(note),
            ]),
          ),
        ),
      ),
    );
  }
}
