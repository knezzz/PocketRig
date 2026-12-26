import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../chat/transcript.dart';
import '../clock.dart';
import '../models.dart';

/// One thing waiting on the person: an agent seat needing input, a waiting loose agent, or a daemon action item
/// addressed to them. The Inbox's Needs you section lists exactly these, and every count is made from them.
class NeedsYouItem {
  NeedsYouItem.seat(RigWithSeats this.rig, Seat this.seat)
      : loose = null,
        action = null;
  NeedsYouItem.loose(LooseAgent this.loose)
      : rig = null,
        seat = null,
        action = null;

  /// [rig]: the feed's rig named by the asker ("lead@conveyor"), when there is one.
  NeedsYouItem.action(AttentionItem this.action, this.rig)
      : seat = null,
        loose = null;

  /// The rig it belongs to: its seat's, or the one an action item's asker names.
  final RigWithSeats? rig;
  final Seat? seat;
  final LooseAgent? loose;
  final AttentionItem? action;

  bool inRig(RigWithSeats r) => rig?.rig.id == r.rig.id;

  /// Counts toward [p]: its rigs' items and its loose agents, and an action item that names no rig of the feed
  /// by the folder it names.
  bool inProject(Project p) {
    if (rig != null) return p.rigs.any(inRig);
    if (loose != null) return p.loose.any((a) => a.id == loose!.id);
    final root = action!.projectRoot;
    return root != null && (isUnder(root, p.path) || p.path == mainCheckout(root));
  }
}

/// The rig an asker's session names: after the FIRST '@' (a rig's name may hold one; pod and member may not). Null with no '@'.
String? askerRig(String? asker) => asker != null && asker.contains('@') ? asker.substring(asker.indexOf('@') + 1) : null;

/// An FYI row to the person (`queue-update:`): it can be replied to or dismissed, but nothing is owed, so it never needs you.
bool isUpdateItem(AttentionItem i) => i.kind == 'update' || i.id.startsWith('queue-update:');

/// A scheduled call that did not reach its agent (the watchdog's missed-duty row, 'A scheduled reminder for <seat> didn't reach
/// it'): the reminder's own state, not a question to the person.
bool isMissedDuty(AttentionItem i) => i.id.contains('qitem-watchdog-missed-');

/// The daemon's own notices to the person: a missed call, or a `human-answer` row (its id says so: 'queue:qitem-human-answer-…'), the
/// record that someone it cannot name answered at a terminal. Nothing is asked; the person can read it and Dismiss it.
bool isNotice(AttentionItem i) => isMissedDuty(i) || i.id.contains('qitem-human-answer-');

/// The open updates to the person, and the scheduled calls that missed (often the only sign a seat is down), for a neutral list of their
/// own: never counted, never amber.
List<NeedsYouItem> updatesList(Iterable<RigWithSeats> rigs, Iterable<AttentionItem> attention) => [
      for (final i in attention)
        if (isUpdateItem(i) || isNotice(i)) NeedsYouItem.action(i, _namedRig(rigs, i)),
    ];

RigWithSeats? _namedRig(Iterable<RigWithSeats> rigs, AttentionItem i) {
  final name = askerRig(i.asker);
  return name == null ? null : rigs.where((r) => r.rig.name == name).firstOrNull;
}

/// What waits on the person on one computer, made once from its feed: the ONE source every '!', amber line, count, list and the
/// board's For-you rows read. A seat waits, a loose agent waits, or an ask is open to the person. Updates and missed scheduled calls
/// never do ([isUpdateItem], [isNotice]).
class WaitsOnYou {
  WaitsOnYou(this.items)
      : askIds = {
          for (final i in items)
            if (i.action?.requestId case final id?) id
        },
        sessions = {
          for (final i in items) ...[
            if (i.seat?.sessionName case final s?) s,
            if (i.loose?.tmuxSession case final s?) s,
            if (i.action?.requestId != null && i.action?.asker != null) i.action!.asker!,
          ]
        };

  /// Nothing waits (a computer not read yet).
  WaitsOnYou.none()
      : items = const [],
        askIds = const {},
        sessions = const {};

  /// Only what the daemon says of these seats themselves, for a screen drawn with no feed (a test, a rig on its own).
  factory WaitsOnYou.ofSeats(Iterable<Seat> seats) => WaitsOnYou([
        for (final s in seats)
          if (s.isAgent && s.state == SeatState.needsYou) NeedsYouItem.seat(RigWithSeats(Rig(id: s.rigId, name: '', nodeCount: 0, runningCount: 0, attentionCount: 0, status: ''), [s]), s),
      ]);

  final List<NeedsYouItem> items;

  /// The request ids of the asks the person can answer.
  final Set<String> askIds;

  /// The tmux sessions that wait on the person.
  final Set<String> sessions;

  /// The seat's own prompt waits (its state, or a seat item): not merely a queue ask it sent. The needs-you card, which types into the
  /// terminal, is for this only.
  bool ownPrompt(Seat s) => s.state == SeatState.needsYou || items.any((i) => i.seat != null && i.seat!.sessionName == s.sessionName);

  bool seat(Seat s) => s.sessionName != null && sessions.contains(s.sessionName);
  bool ask(QueueItem q) => askIds.contains(q.id);
}

/// The one needs-you list. Its length is the tab badge; cards, tallies and rig rows count the items in them. Every open ask the daemon
/// addresses to the person is in it, whatever became of the seat that sent it: it still needs an answer. Updates are not.
List<NeedsYouItem> needsYouList(Iterable<RigWithSeats> rigs, Iterable<LooseAgent> loose, Iterable<AttentionItem> attention) {
  RigWithSeats? named(AttentionItem i) => _namedRig(rigs, i);

  return [
    for (final r in rigs)
      for (final s in r.seats)
        if (s.isAgent && s.state == SeatState.needsYou) NeedsYouItem.seat(r, s),
    for (final a in loose)
      if (a.waiting) NeedsYouItem.loose(a),
    for (final i in attention)
      // Open asks to the person; updates, missed scheduled calls, health, proof and workflow records are not rows to answer.
      if (i.kind == 'action' && !isUpdateItem(i) && !isNotice(i)) NeedsYouItem.action(i, named(i)),
  ];
}

/// The seat an action item points at, as (rig name, seat): the rig's own seat when [rigs] has it, so a Claude seat
/// opens in its chat; else a seat named by the asker's session (a rig that's gone still opens its terminal). Null
/// when the item names no asker: there is nobody to open.
(String, Seat)? attentionTarget(List<RigWithSeats> rigs, String? asker) {
  if (asker == null) return null;
  final found = [
    for (final r in rigs)
      for (final s in r.seats)
        if (s.sessionName == asker) (r.rig.name, s)
  ].firstOrNull;
  return found ?? (askerRig(asker) ?? '', Seat(rigId: '', logicalId: asker.split('@').first, sessionName: asker));
}

/// The exact command, file or address a tool call wants; null when it has none.
String? toolCallTarget(ToolCall c) {
  String? s(String k) => switch (c.input[k]) { final String v when v.trim().isNotEmpty => v.trim(), _ => null };
  return switch (c.name) {
    'Bash' => s('command'),
    _ => s('file_path') ?? s('notebook_path') ?? s('url') ?? s('command') ?? s('path') ?? s('pattern') ?? s('query'),
  };
}

/// What a seat is asking, from the daemon's needs-input reason. OpenRig
/// sends codes (`permission_prompt`, `selection_prompt`, `idle_prompt`);
/// older daemons and the hook sent `Bash: npm test` or free text.
class PermissionAsk {
  PermissionAsk({this.tool, required this.detail, bool? permission, this.always, this.why, this.partial = false}) : isPermission = permission ?? tool != null;
  final String? tool;
  final String detail;

  /// What the terminal's own second option says "Always" covers (`git push:*`), read from its screen; null when not read:
  /// never guessed.
  final String? always;

  /// The call's own reason (a Bash call's description), when the log gave one: the screen shows it under the command.
  final String? why;

  /// [detail] is only the start of the command (a hook cuts the reason at its first line and at 160 characters): it says so, and the
  /// rest is in the terminal.
  final bool partial;
  static const more = ' … (more in its terminal)';

  /// The detail of a seat that waits with nothing more to say: the card's title already says "is waiting for you".
  static const waiting = 'Waiting for your input';

  /// The detail without the [more] note.
  String get rawDetail => partial && detail.endsWith(more) ? detail.substring(0, detail.length - more.length) : detail;

  /// This ask with its detail marked as the start of a longer command.
  PermissionAsk asPartial() => partial
      ? this
      : PermissionAsk(tool: tool, detail: '$detail$more', permission: isPermission, always: always, why: why, partial: true);

  /// A tool call waiting for Allow / Always / Deny, rather than a question.
  final bool isPermission;

  // `Bash(npm test)` closes its parenthesis; `Bash: echo $(date)` is plain text after the colon, its last ')' part of it.
  static final _toolCall = RegExp(r'^([A-Z][A-Za-z]+)\((.*)\)$', dotAll: true);
  static final _toolLine = RegExp(r'^([A-Z][A-Za-z]+):\s*(.*)$', dotAll: true);

  factory PermissionAsk.from(Seat seat) {
    final r = seat.needsInputReason?.trim();
    if (r == null || r.isEmpty) return PermissionAsk(detail: 'Waiting for permission — see the terminal');
    switch (r) {
      // The daemon knows a permission menu is up, not which tool asked.
      // Claude's own "waiting" status (what the daemon reports when no hook arrives) is any dialog: permission, selection, trust, plan.
      // A permission ask only when the feed saw the screen and the log agree on the call (askDetail); else the plain card.
      case 'dialog owns input':
        final d = seat.askDetail;
        if (d != null && d.isNotEmpty) return PermissionAsk(tool: seat.askTool, detail: d, permission: true, always: seat.askAlways);
        return PermissionAsk(detail: PermissionAsk.waiting);
      case 'permission_prompt':
        // The feed read what it waits on from the log or the terminal; without either, say so shortly.
        final d = seat.askDetail;
        if (d != null && d.isNotEmpty) return PermissionAsk(tool: seat.askTool, detail: d, permission: true, always: seat.askAlways);
        return PermissionAsk(detail: 'Needs approval, open its terminal', permission: true);
      case 'selection_prompt':
        return PermissionAsk(detail: 'Asked you to pick an option');
      case 'idle_prompt':
        return PermissionAsk(detail: PermissionAsk.waiting);
    }
    final m = _toolCall.firstMatch(r) ?? _toolLine.firstMatch(r);
    if (m != null && m.group(2)!.trim().isNotEmpty) {
      final a = PermissionAsk(tool: m.group(1), detail: m.group(2)!.trim());
      return a.detail.length >= 160 ? a.asPartial() : a; // the hook cuts the reason at 160 characters
    }
    return PermissionAsk(detail: r);
  }

  /// The call a log's newest line waits on (a tool call with no result yet), as an ask; null when the log shows none, or the
  /// call is a question (AskUserQuestion has its own card).
  static PermissionAsk? fromLog(List<String> lines) {
    if (lines.isEmpty) return null;
    final c = (ChatTranscript()..addAll(lines)).items.whereType<ToolCall>().lastOrNull;
    // An MCP call is `mcp__github__delete_repository`; the dialog shows it as `github - delete_repository(repo: prod) (MCP)`.
    if (c != null && !c.done && c.name.startsWith('mcp__')) {
      final parts = c.name.split('__');
      final label = parts.length < 3 ? c.name : '${parts[1]} - ${parts.sublist(2).join('__')}';
      final args = [for (final e in c.input.entries) '${e.key}: ${e.value is String ? e.value : jsonEncode(e.value)}'].join(', ');
      return PermissionAsk(tool: label, detail: '$label($args) (MCP)', permission: true);
    }
    final d = c == null || c.done || c.name == 'AskUserQuestion' ? null : toolCallTarget(c);
    final why = switch (c?.input['description']) { final String v when v.trim().isNotEmpty => v.trim(), _ => null };
    return d == null ? null : PermissionAsk(tool: c!.name, detail: d, permission: true, why: why);
  }

  /// How many calls in a log have no result yet. A dialog that says nothing of its tool (the daemon's 'dialog owns input') is a
  /// permission for the log's one open call only when it is the only one: with another open (an ExitPlanMode or AskUserQuestion
  /// whose dialog is up) the dialog may be that one, and Allow would answer it.
  static int unfinishedCalls(List<String> lines) => (ChatTranscript()..addAll(lines)).items.whereType<ToolCall>().where((c) => !c.done).length;

  /// What a terminal's permission dialog asks, from its visible [screen]. Claude's dialog has a header (`Bash command`,
  /// `Edit file`), then the request, then the question (`Do you want to proceed?`) and numbered choices; another agent's
  /// has the request above its question. A command is kept whole (every line down to the question, its description line
  /// included, so nothing is cut), a file tool gives the line under its header. [always] is what option 2 says it covers.
  /// Null when no dialog shows or nothing is above it.
  static PermissionAsk? fromScreen(String screen) {
    final raw = screen.split('\n');
    final lines = [for (final l in raw) l.replaceAll(RegExp(r'[│╭╮╰╯─┌┐└┘├┤]'), '').trim()];
    final option = RegExp(r'^(?:[❯›>]\s*)?\d\.\s+\S');
    // The lowest "1." is the live dialog: a scrollback read also holds earlier ones.
    final choice = lines.lastIndexWhere((l) => RegExp(r'^(?:[❯›>]\s*)?1\.\s+\S').hasMatch(l));
    if (choice <= 0) return null;
    // Option 2's own words, joined over the lines it wraps onto: "Yes, and don't ask again for git push commands in /w".
    String? always;
    if (choice + 1 < lines.length) {
      final two = RegExp(r'^(?:[❯›>]\s*)?2\.\s+(.*)$').firstMatch(lines[choice + 1]);
      if (two != null) {
        final text = [two.group(1)!];
        for (var i = choice + 2; i < lines.length && lines[i].isNotEmpty && !option.hasMatch(lines[i]); i++) {
          text.add(lines[i]);
        }
        final m = RegExp(r"don't ask again for (.+?)(?:\s+in\s+\S+)?$").firstMatch(text.join(' '));
        // "this command" is no rule to name: nothing is shown for it.
        if (m != null && !RegExp(r'^this\b').hasMatch(m.group(1)!)) always = m.group(1)!.replaceFirst(RegExp(r'\s+commands?$'), '');
      }
    }
    // The header that opens the request: Claude's (`Bash command`, `Edit file`…) (a Codex prompt has none: it gets no detail). Without
    // one the request may have scrolled off, and a partial command must never pass for the whole: no ask.
    final header = RegExp(r'^(Bash command|(Edit|Write|Create|Overwrite|Read|Update) file|Fetch|Tool use)$');
    var q = choice - 1;
    while (q >= 0 && lines[q].isEmpty) {
      q--;
    }
    if (q < 0) return null;
    final end = lines[q].endsWith('?') && !header.hasMatch(lines[q]) ? q : q + 1; // the question closes Claude's request
    // Walk up from the question and stay inside the live dialog: an answered dialog, its output or another question above is a
    // different request, so the first option line, line ending in '?' or tool marker (⏺ ⎿) ends the walk. The header is the
    // TOPMOST one in that block (Claude's is the block's first line): a header word inside the command (a heredoc line
    // 'Fetch') is part of the command, not a header. When the walk ended at such a line, the header must open the block (a
    // blank line, the box's border, above it), or the lines above it could be the middle of a command: no ask.
    var h = -1;
    var stopped = false;
    for (var i = end - 1; i >= 0 && i >= end - 80; i--) {
      final l = lines[i];
      if (header.hasMatch(l)) {
        h = i;
      } else if (option.hasMatch(l) || l.endsWith('?') || l.startsWith('⏺') || l.startsWith('⎿')) {
        stopped = true;
        break;
      }
    }
    if (h > 0 && lines[h - 1].isNotEmpty && (stopped || end > 80)) return null;
    if (h < 0) return null;
    var body = [for (final l in lines.sublist(h + 1, end)) if (l.isNotEmpty) l];
    // The dashed rules are Claude's own: bare lines, as dialogShows counts them (a boxed '│ ╌╌╌' line is the command's).
    final rules = [for (var i = h + 1; i < end; i++) if (RegExp(r'^[ \t]*╌{10,}[ \t]*$').hasMatch(raw[i])) i];
    // A call an `ask` rule stopped is drawn between two dashed rules, with the rule's own words under it:
    //   Bash command / Run shell command / ╌╌╌ / the command / ╌╌╌ / Rule Bash(git *) … says to ask. / /permissions to update rules
    // Exactly two: a command with a dashed line of its own makes more, and its middle could read as another, shorter call.
    if (rules.isNotEmpty) {
      if (rules.length != 2) return null;
      body = [for (var i = rules[0] + 1; i < rules[1]; i++) if (lines[i].isNotEmpty) lines[i]];
    }
    if (body.isEmpty) return null;
    final tool = switch (lines[h].split(' ').first) {
      'Bash' => 'Bash',
      // An MCP tool's own label ("github - delete_repository"), so the question names it.
      'Tool' => body.first.replaceFirst(RegExp(r'\s*\(.*$'), ''),
      'Edit' || 'Update' => 'Edit',
      'Write' || 'Create' || 'Overwrite' => 'Write',
      'Read' => 'Read',
      _ => 'WebFetch'
    };
    return PermissionAsk(
        tool: tool,
        detail: tool == 'Bash' || lines[h].startsWith('Tool') ? [for (final l in body) l.replaceFirst(RegExp(r'^[\$>]\s+'), '')].join('\n') : body.first,
        permission: true,
        always: always);
  }

  /// Whether this ask (read from the screen) is the call [log] names: the same tool, and the log's command or file is what the
  /// screen shows (whitespace aside; the command alone, or with its description line). The log lags the screen by a sync, so a call that is not on
  /// the screen is an earlier one.
  bool matchesLog(PermissionAsk log) {
    String n(String x) => x.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (tool != null && tool != log.tool) return false;
    final screen = n(detail), call = n(log.detail);
    // An MCP call: the screen may add the tool's own description after it.
    if (call.endsWith(' (MCP)')) {
      // Only the description line may follow: another "(MCP)" in the rest is an argument of another call that begins like this one.
      return screen == call || (screen.startsWith('$call ') && !screen.substring(call.length).contains('(MCP)'));
    }
    if (tool == 'Bash' || log.tool == 'Bash') return screen == call || (log.why != null && screen == n('$call ${log.why}'));
    return screen.isNotEmpty && (call == screen || call.endsWith('/$screen'));
  }

  String question(String seat) => switch (tool) {
        'Bash' => 'Allow $seat to run this command?',
        'Edit' || 'Write' || 'MultiEdit' || 'NotebookEdit' => 'Allow $seat to edit this file?',
        'WebFetch' => 'Allow $seat to fetch this page?',
        null => 'Allow $seat to continue?',
        final t => 'Allow $seat to use $t?',
      };

  /// What "Always allow" covers, as the terminal's own option 2 says it; null when that was not read (never a guess).
  String? get alwaysScope => always;
}

/// One seat that needs you, with everything the banner names:
/// role › rig › project › device.
class SeatAlert {
  SeatAlert({required this.host, required this.rig, required this.seat, this.project});
  final Host host;
  final Rig rig;
  final Seat seat;
  final String? project;

  String get key => '${host.id}|${seat.sessionName ?? '${rig.id}/${seat.logicalId}'}';
  String get path => [seat.logicalId, rig.name, project, host.name].whereType<String>().join(' › ');
  PermissionAsk get ask => PermissionAsk.from(seat);
  bool get isPermission => ask.isPermission;
  String get kind => isPermission ? NotifyKind.permission.id : NotifyKind.question.id;
  String get title => isPermission ? '${seat.logicalId} needs approval' : '${seat.logicalId} asked a question';
}

/// Which seats just started waiting, for the banner. Every host's feed
/// reports each refresh; the first report per host only seeds, so opening
/// the app doesn't replay old asks.
class NeedsYouAlerts extends ChangeNotifier {
  /// Alert keys seen waiting in each host's last report.
  final Map<String, Set<String>> _known = {};
  final List<SeatAlert> _queue = [];

  String? _focused;

  /// The seat on screen right now (chat or terminal): no banner for it.
  /// Opening a seat also takes down the banner it already has, since the
  /// screen shows the same ask with the same buttons.
  String? get focusedSession => _focused;
  set focusedSession(String? session) {
    _focused = session;
    if (session == null) return;
    final n = _queue.length;
    _queue.removeWhere((a) => a.seat.sessionName == session);
    if (_queue.length != n) notifyListeners();
  }

  SeatAlert? get current => _queue.firstOrNull;

  /// Seats swiped away for a while, by alert key: until when.
  final Map<String, DateTime> _snoozed = {};

  /// How long a swipe up keeps a seat's banner away.
  static const snoozeFor = Duration(minutes: 10);

  /// Banners waiting behind the one shown.
  int get queued => _queue.length;

  void report(Host host, List<SeatAlert> waiting, {DateTime? now}) {
    final t = now ?? appNow();
    final keys = {for (final a in waiting) a.key};
    final known = _known[host.id];
    final before = _queue.length;
    _queue.removeWhere((a) => a.host.id == host.id && !keys.contains(a.key));
    _snoozed.removeWhere((key, _) => key.startsWith('${host.id}|') && !keys.contains(key));
    var changed = _queue.length != before;
    for (final a in waiting) {
      final until = _snoozed[a.key];
      if (until != null) {
        if (t.isBefore(until)) continue;
        // The snooze is over and it's still waiting: up it comes again.
        _snoozed.remove(a.key);
      } else if (known == null || known.contains(a.key)) {
        continue;
      }
      if (!host.notifyKinds.contains(a.kind)) continue;
      if (a.seat.sessionName != null && a.seat.sessionName == _focused) continue;
      if (_queue.any((x) => x.key == a.key)) continue;
      _queue.add(a);
      changed = true;
    }
    _known[host.id] = keys;
    if (changed) notifyListeners();
  }

  /// Swiped up: [a]'s banner stays away for [snoozeFor] (or [d]), then comes
  /// back if the seat is still waiting.
  void snooze(SeatAlert a, {Duration d = snoozeFor, DateTime? now}) {
    _snoozed[a.key] = (now ?? DateTime.now()).add(d);
    dismiss(a);
  }

  /// [hostId] was removed: its banners go with it.
  void forgetHost(String hostId) {
    _known.remove(hostId);
    final n = _queue.length;
    _queue.removeWhere((a) => a.host.id == hostId);
    if (_queue.length != n) notifyListeners();
  }

  void dismiss(SeatAlert a) {
    _queue.removeWhere((x) => x.key == a.key);
    notifyListeners();
  }

  /// [seat] was answered somewhere (chat, terminal, Needs you tab): its
  /// banner goes straight away instead of waiting for the next refresh to
  /// notice the seat stopped waiting.
  void answered(Seat seat) {
    // Still waiting after a moment: the next ask (see [answerSettle]) gets its banner.
    final alert = _queue.where((a) => a.seat.sessionName != null && a.seat.sessionName == seat.sessionName).firstOrNull;
    if (alert != null) _snoozed[alert.key] = DateTime.now().add(answerSettle);
    final n = _queue.length;
    _queue.removeWhere((a) => a.seat.sessionName != null && seat.sessionName != null
        ? a.seat.sessionName == seat.sessionName
        : a.seat.rigId == seat.rigId && a.seat.logicalId == seat.logicalId);
    if (_queue.length != n) notifyListeners();
  }

  /// Puts [a] up straight away (tests and goldens).
  @visibleForTesting
  void show(SeatAlert a) {
    _queue.insert(0, a);
    notifyListeners();
  }

  @visibleForTesting
  void reset() {
    _known.clear();
    _queue.clear();
    _snoozed.clear();
    _focused = null;
    notifyListeners();
  }
}

final needsYouAlerts = NeedsYouAlerts();

/// How long an answered ask stays hidden while the daemon still reports it: it lags the keypress. After
/// that a seat that still waits is asking something new (an agent's parallel tool calls ask one by one).
const answerSettle = Duration(seconds: 4);

/// What identifies the ask a seat is showing; it changes when the next one comes.
String askSig(Seat s) => '${s.needsInputReason}|${s.waitingSince}';

/// Whether a seat that still waits, [since] it was answered while it showed [sig], has a new ask.
bool askMoved(Seat now, String sig, DateTime since) =>
    now.needsInput && (askSig(now) != sig || DateTime.now().difference(since) >= answerSettle);

/// The ask a card was just answered on: [hides] says so until the seat asks something new (or 30 s pass), so an answered
/// card never sits there looking unanswered while the daemon's feed lags. Every card that answers keeps one.
class AnsweredAsk {
  (DateTime, String)? _a;

  void mark(Seat s) => _a = (DateTime.now(), askSig(s));

  bool hides(Seat s) {
    final a = _a;
    if (a == null) return false;
    if (askMoved(s, a.$2, a.$1) || DateTime.now().difference(a.$1) > const Duration(seconds: 30)) {
      _a = null;
      return false;
    }
    return true;
  }
}

/// Agents waiting on you across every host, for the tab label.
final needsYouCount = ValueNotifier<int>(0);
