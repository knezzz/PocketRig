import 'dart:convert';

import '../chat/transcript.dart' show ToolCall;
import '../models.dart';
import 'needs_you.dart' show PermissionAsk, toolCallTarget;
import 'projects.dart' show shQuote;

/// A Claude Code dialog (permission, question, trust) has numbered choices (`❯ 1. Yes`) or, without numbers, an
/// `Esc to cancel` footer. The watcher uses the same rule: change host/watcher/pocketrig-watcher.mjs together.
final _choice = RegExp(r'^\s*(?:❯\s*)?[1-9]\.\s+\S|\bEsc to cancel\b', multiLine: true, caseSensitive: false);

/// Whether [screen], the visible text of a Claude pane, shows no dialog. An empty screen proves nothing. A numbered
/// list in the chat counts as a dialog: that only keeps the daemon's word.
bool noDialogOnScreen(String screen) => screen.trim().isNotEmpty && !_choice.hasMatch(screen);

/// A real dialog, for the send guard: the option under the cursor (`❯ 1.`) or the `Esc to cancel` footer. A numbered list in
/// the agent's own output ('1. Fix x') is not one, or ordinary replies would stop every message.
final _realDialog = RegExp(r'^\s*❯\s*[1-9]\.\s+\S|\bEsc to cancel\b', multiLine: true, caseSensitive: false);

/// [_realDialog] as the extended regex `grep -Ei` takes, for scripts that look at a pane on the host (the Auto switch): one rule in
/// two syntaxes, tested against the same fixture panes. Bytes only, so it works under a shell with no UTF-8 locale.
const realDialogGrep = r'^[[:space:]]*❯[[:space:]]*[1-9]\.[[:space:]]+[^[:space:]]|Esc to cancel';

/// Whether [screen] shows a Claude dialog (a permission prompt, an AskUserQuestion menu, the trust dialog), by the stricter
/// [_realDialog] rule; an empty screen answers no. [noDialogOnScreen] is the watcher's rule and leans the other way on purpose.
bool dialogOnScreen(String screen) => screen.trim().isNotEmpty && _realDialog.hasMatch(screen);

/// The watcher's screen reader (PROMPT_AWK in host/watcher/pocketrig-watcher.mjs), word for word: change both together.
/// It prints permission, dialog or none.
const promptAwk = r'''
# What a Claude screen has up: permission, dialog or none. Only what is below the last solid line counts: above it the
# person own words ("1. Yes ...") look like a menu, and the input box sits between two such lines.
/^[ \t]*──────────(─)*[ \t]*$/ { n = 0; next }
{ line[++n] = $0 }
END {
  for (i = 1; i <= n; i++) {
    l = line[i]
    option = (l ~ /^[ \t]*(❯[ \t]*)?[1-9]\.[ \t]/)
    # The footer wording changes between versions: any case, anywhere on its line.
    cancel = (tolower(l) ~ /esc to cancel/)
    footer = (cancel || index(l, "·") > 0)
    # A short pane scrolls the menu: "↑ 1 more line" sits between the options and the footer.
    scrolled = (l ~ /^[ \t]*(↑|↓)[ \t]+[0-9]+ more line/)
    if (l ~ /^[ \t]*❯[ \t]*[1-9]\.[ \t]/ || cancel) dialog = 1
    if (l ~ /Showing detailed transcript/) transcript = 1
    if (l ~ /Do you want|Would you like/) { asked = 1; menu = selected = hint = 0; foot = ""; continue }
    if (!asked) continue
    if (!menu) {
      if (!option) continue
      if (l !~ /^[ \t]*(❯[ \t]*)?1\.[ \t]+Yes/) { asked = 0; continue }
      menu = 1
    } else if (hint ? option : !(option || footer || scrolled || l ~ /^[ \t]*$/ || l ~ /^    /)) {
      asked = menu = selected = hint = 0
      foot = ""
      continue
    }
    if (option && l ~ /❯/) selected = 1
    # A middle dot alone proves nothing (a status line has them): what follows the options must end up saying esc to cancel.
    if (footer && !option && (cancel || l !~ /^    /)) hint = 1
    if (hint) foot = foot " " l
  }
  out = "none"
  if (dialog) out = "dialog"
  gsub(/[ \t]+/, " ", foot)
  if (menu && selected && (!hint || tolower(foot) ~ /esc to cancel/)) out = "permission"
  if (transcript) out = "dialog"
  print out
}
''';

/// What a card showed of the prompt it answers, in the terms its dialog shows it: the answer goes only into that same
/// dialog ([dialogShows]). Built from the agent's own log ([ShownPrompt.ofCall], [ShownPrompt.ofAsk]): the screen's text
/// alone could be steered by what the agent printed.
sealed class ShownPrompt {
  const ShownPrompt();

  /// What [c], the call a permission dialog asks about, shows there; null for a tool whose dialog this can't match (a plan
  /// approval shows the plan, not the call): such a card is answered in the terminal.
  static ShownPrompt? ofCall(ToolCall c) {
    String? s(String k) => switch (c.input[k]) { final String v when v.isNotEmpty => v, _ => null };
    if (c.name.startsWith('mcp__')) {
      final parts = c.name.split('__');
      if (parts.length < 3) return null;
      return ShownMcp(parts.sublist(2).join('__'), mcpArgs(c.input));
    }
    final path = s('file_path');
    // A file card names the change too: the same file with another change is another request.
    if (c.name == 'Edit' && path != null && c.input['old_string'] is String && c.input['new_string'] is String) {
      return ShownEdit(path, c.input['old_string'] as String, c.input['new_string'] as String, all: c.input['replace_all'] == true);
    }
    if (c.name == 'Write' && path != null && c.input['content'] is String) return ShownWrite(path, c.input['content'] as String);
    return _of(c.name, switch (c.name) { 'Bash' => s('command'), 'WebFetch' => s('url'), _ => null });
  }

  /// What a card shows for [ask], read from [call] (the log's call the card is about) when it is that same call: only the call
  /// has an edit's change or a new file's content. Else [ofAsk].
  static ShownPrompt? of(PermissionAsk ask, ToolCall? call) =>
      call != null && !call.done && call.name == ask.tool && !ask.partial && toolCallTarget(call) == ask.rawDetail.trim()
          ? ofCall(call)
          : ofAsk(ask);

  /// What a card's [ask] shows (its tool and detail, from the log: [PermissionAsk.fromLog] or the feed); null when it names no
  /// tool, holds only the start of a longer command, or is a tool this can't match. An edit or a new file's ask holds only its
  /// path, not the change: null, so it is answered in the terminal (or through [of], with the call).
  static ShownPrompt? ofAsk(PermissionAsk ask) {
    final tool = ask.tool;
    if (tool == null || ask.partial) return null;
    final d = ask.rawDetail;
    // PermissionAsk.fromLog writes an MCP call as `server - tool(k: v, …) (MCP)`, its tool as `server - tool`.
    if (tool.contains(' - ') && d.startsWith('$tool(') && d.endsWith(') (MCP)')) {
      return ShownMcp(tool.substring(tool.indexOf(' - ') + 3), d.substring(tool.length + 1, d.length - ') (MCP)'.length));
    }
    return _of(tool, d);
  }

  static ShownPrompt? _of(String tool, String? v) => v == null || v.isEmpty
      ? null
      : switch (tool) {
          'Bash' => ShownCommand(v),
          'Read' => ShownRead(v),
          'WebFetch' => ShownFetch(v),
          _ => null,
        };

  /// An MCP call's arguments as `k: v, k2: v2` (a string as is, anything else as JSON): PermissionAsk.fromLog's words.
  static String mcpArgs(Map<String, Object?> input) =>
      [for (final e in input.entries) '${e.key}: ${e.value is String ? e.value : jsonEncode(e.value)}'].join(', ');
}

/// A Bash call's whole command.
class ShownCommand extends ShownPrompt {
  const ShownCommand(this.command);
  final String command;
}

/// An Edit: its file (as the log has it, an absolute path), the text it replaces and the text it puts there ([all]: every
/// occurrence).
class ShownEdit extends ShownPrompt {
  const ShownEdit(this.path, this.oldText, this.newText, {this.all = false});
  final String path;
  final String oldText;
  final String newText;
  final bool all;
}

/// A Write: its file and the whole content it writes.
class ShownWrite extends ShownPrompt {
  const ShownWrite(this.path, this.content);
  final String path;
  final String content;
}

/// The file a Read outside the project is for.
class ShownRead extends ShownPrompt {
  const ShownRead(this.path);
  final String path;
}

/// The address a WebFetch is for.
class ShownFetch extends ShownPrompt {
  const ShownFetch(this.url);
  final String url;
}

/// An MCP tool (its own name, without the server) and its arguments ([ShownPrompt.mcpArgs]).
class ShownMcp extends ShownPrompt {
  const ShownMcp(this.tool, this.args);
  final String tool;
  final String args;
}

/// A question menu: the first question's text and its options' labels, the page the menu opens on.
class ShownQuestion extends ShownPrompt {
  const ShownQuestion(this.question, this.options);
  final String question;
  final List<String> options;
}

final _optionOne = RegExp(r'^[ \t]*(❯[ \t]*)?1\.[ \t]');
final _solidRule = RegExp(r'^[ \t]*─{10,}[ \t]*$');
final _dashRule = RegExp(r'^[ \t]*╌{10,}[ \t]*$');

/// The live dialog on [screen]: its lines from the last solid rule above the lowest "1." option to the end (all of them
/// when that rule has scrolled off), trailing blanks dropped. The conversation above the rule can quote any command, an
/// answered ask's included, so only this part counts. Null without a "1." option. [dialogAwk] cuts the same lines on the host.
String? dialogRegion(String screen) {
  final lines = [for (final l in screen.split('\n')) l.replaceFirst(RegExp(r'[ \t]+$'), '')];
  final i = lines.lastIndexWhere(_optionOne.hasMatch);
  if (i < 0) return null;
  final s = lines.sublist(0, i).lastIndexWhere(_solidRule.hasMatch);
  final region = lines.sublist(s + 1);
  while (region.isNotEmpty && region.last.isEmpty) {
    region.removeLast();
  }
  return region.join('\n');
}

/// Prints `same` when the screen's live dialog, cut as [dialogRegion] cuts it, is exactly ENVIRON PRDIALOG (the one the app
/// read and matched to the card a moment before), else `other`. No POSIX classes: mawk lacks them.
const dialogAwk = r'''
{ l = $0; sub(/[ \t]+$/, "", l); line[++n] = l }
END {
  for (i = n; i > 0; i--) if (line[i] ~ /^[ \t]*(❯[ \t]*)?1\.[ \t]/) break
  if (i == 0) { print "other"; exit }
  for (s = i - 1; s > 0; s--) if (line[s] ~ /^[ \t]*──────────(─)*[ \t]*$/) break
  while (n > s && line[n] == "") n--
  t = ""
  for (j = s + 1; j <= n; j++) t = t line[j] (j < n ? "\n" : "")
  print (t == ENVIRON["PRDIALOG"] ? "same" : "other")
}
''';

/// A dialog line without its box side: one leading space, then `│ ` (a wrapped command's lines carry it; the space after it
/// is the command's own, kept so a line broken at a space joins back exactly).
String _unbox(String l) {
  var t = l.startsWith(' ') ? l.substring(1) : l;
  if (t.startsWith('│ ')) {
    t = t.substring(2);
  } else if (t.startsWith('│')) {
    t = t.substring(1);
  }
  return t;
}

/// Whether [region] ([dialogRegion]) is the dialog [shown] is for, matched whole: the tool's own header, then the whole
/// command, path, address or MCP tool and arguments, joined back over the lines the pane wrapped them onto. A relative path
/// is the session's [cwd] plus it; without a [cwd] only an absolute one matches. Anything unexpected is no match.
bool dialogShows(String region, ShownPrompt shown, {String? cwd}) {
  final lines = region.split('\n');
  final h = lines.indexWhere((l) => l.trim().isNotEmpty);
  if (h < 0) return false;
  final header = lines[h].trim();
  // The lines between the first two dashed rules: the request itself.
  List<String>? block() {
    final a = lines.indexWhere(_dashRule.hasMatch, h);
    final b = a < 0 ? -1 : lines.indexWhere(_dashRule.hasMatch, a + 1);
    return b < 0 ? null : [for (final l in lines.sublist(a + 1, b)) _unbox(l)];
  }

  switch (shown) {
    case ShownCommand(:final command):
      final b = block();
      return header == 'Bash command' && b != null && b.join() == command.replaceAll('\n', '');
    case ShownEdit(:final path) || ShownWrite(:final path):
      return _fileShows(lines, h, header, shown, path, cwd);
    case ShownRead(:final path):
      final b = block();
      return header == 'Read file' && b != null && b.join() == 'Read($path)';
    case ShownFetch(:final url):
      final b = block()?.join();
      if (!header.startsWith('Fetch') || b == null || !b.startsWith('url: $url')) return false;
      final rest = b.substring('url: $url'.length);
      return rest.isEmpty || rest.startsWith('prompt:');
    case ShownMcp(:final tool, :final args):
      // "Context7 — Resolve-Library-Id Tool: (MCP)": the part after the dash names the tool.
      final title = h + 1 < lines.length ? lines[h + 1].trim() : '';
      final dash = title.lastIndexOf(' — ');
      if (header != 'Tool use' || !title.endsWith('(MCP)') || dash < 0) return false;
      String norm(String x) => x.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
      final named = title.substring(dash + 3).replaceFirst(RegExp(r'\s*(Tool:)?\s*\(MCP\)$'), '');
      if (norm(named) != norm(tool)) return false;
      final b = block();
      if (b == null) return false;
      // One `key: value` line per argument (a string in JSON quotes); a line without a key continues the one above.
      final key = RegExp(r'^([A-Za-z_][A-Za-z0-9_]*): (.*)$');
      final parts = <String>[];
      for (final l in b) {
        if (key.hasMatch(l) || parts.isEmpty) {
          parts.add(l);
        } else {
          parts[parts.length - 1] += l;
        }
      }
      final shownArgs = [
        for (final p in parts)
          if (key.firstMatch(p) case final m?) '${m[1]}: ${_jsonString(m[2]!) ?? m[2]}' else p,
      ].join(', ');
      return shownArgs == args;
    case ShownQuestion(:final question, :final options):
      // The page's header (the question's tab), its text, then numbered options; each option's description sits under it.
      final one = lines.indexWhere(_optionOne.hasMatch, h + 1);
      if (one < 0) return false;
      String flat(String x) => x.trim().replaceAll(RegExp(r'\s+'), ' ');
      if (flat(lines.sublist(h + 1, one).join(' ')) != flat(question)) return false;
      final labels = <String>[];
      for (final l in lines.sublist(one)) {
        final m = RegExp(r'^[ \t]*(?:❯[ \t]*)?(\d+)\.[ \t]+(?:\[.\][ \t]+)?(.*)$').firstMatch(l);
        if (m != null && int.parse(m[1]!) == labels.length + 1) labels.add(flat(m[2]!));
      }
      if (labels.length < options.length) return false;
      for (var i = 0; i < options.length; i++) {
        if (labels[i] != flat(options[i])) return false;
      }
      return true;
  }
}

/// Whether a file dialog ([lines], its first line at [h]) is [shown]'s change to [path], whole when it fits on the pane.
/// Each tool has its own header: an Edit's is "Edit file"; a Write's "Create file" (a new file) or "Overwrite file" (a diff
/// against the old one). When the change is too long for the pane, Claude Code scrolls the dialog itself ("↑ 53 more lines")
/// and its top (header, path, the start of the change) is gone: then the question names the file and every line still shown
/// must be the card's.
bool _fileShows(List<String> lines, int h, String header, ShownPrompt shown, String path, String? cwd) {
  final name = path.split('/').where((p) => p.isNotEmpty).lastOrNull ?? path;
  final question = lines.lastWhere((l) => l.trim().startsWith('Do you want'), orElse: () => '').trim();
  final clipped = !header.endsWith(' file') && lines.any((l) => RegExp(r'^\s*↑ \d+ more line').hasMatch(l));
  final List<String> rows;
  final String kind;
  if (clipped) {
    // The rows still shown, down to the dashed rule that closes the change.
    final end = lines.indexWhere(_dashRule.hasMatch, h);
    if (end < 0) return false;
    rows = lines.sublist(h, end);
    kind = switch (question) {
      _ when question == 'Do you want to make this edit to $name?' => 'Edit file',
      _ when question == 'Do you want to create $name?' => 'Create file',
      _ when question == 'Do you want to overwrite $name?' => 'Overwrite file',
      _ => '',
    };
  } else {
    final a = lines.indexWhere(_dashRule.hasMatch, h + 1);
    final b = a < 0 ? -1 : lines.indexWhere(_dashRule.hasMatch, a + 1);
    if (b < 0) return false;
    final p = [for (final l in lines.sublist(h + 1, a)) _unbox(l)].join().trim();
    if (!(p == path || (!p.startsWith('/') && cwd != null && '${cwd.replaceFirst(RegExp(r'/+$'), '')}/$p' == path))) return false;
    rows = lines.sublist(a + 1, b);
    kind = header;
  }
  switch (shown) {
    case ShownEdit(:final oldText, :final newText, :final all) when kind == 'Edit file':
      final d = _diffRows(rows, signs: true, clipped: clipped);
      if (d == null || !d.any((r) => r.$2 != ' ')) return false;
      if (clipped) {
        // Only a window of the change shows: each removed line must be one of the old text's, each added one the new text's.
        return d.every((r) => switch (r.$2) { '-' => _lineOf(r.$3, oldText), '+' => _lineOf(r.$3, newText), _ => true });
      }
      final o = [for (final r in d) if (r.$2 != '+') r.$3].join('\n');
      final n = [for (final r in d) if (r.$2 != '-') r.$3].join('\n');
      if (all) return o.contains(oldText) && o.replaceAll(oldText, newText) == n;
      // The old side with the old text put back as the new at one place it occurs is exactly the new side.
      for (var i = o.indexOf(oldText); i >= 0 && oldText.isNotEmpty; i = o.indexOf(oldText, i + 1)) {
        if (o.replaceRange(i, i + oldText.length, newText) == n) return true;
      }
      return false;
    case ShownWrite(:final content) when kind == 'Create file':
      final d = _diffRows(rows, signs: false, clipped: clipped);
      final want = (content.endsWith('\n') ? content.substring(0, content.length - 1) : content).split('\n');
      if (d == null || d.isEmpty || !d.every((r) => r.$1 != null && r.$1! <= want.length && want[r.$1! - 1] == r.$3)) return false;
      // Whole: every line, in order, from the first.
      return clipped || (d.length == want.length && d.first.$1 == 1);
    case ShownWrite(:final content) when kind == 'Overwrite file':
      // A diff against the old file: each added line is the card's line at its number; the old lines aren't the card's to know.
      final d = _diffRows(rows, signs: true, clipped: clipped);
      final want = (content.endsWith('\n') ? content.substring(0, content.length - 1) : content).split('\n');
      final added = d?.where((r) => r.$2 == '+').toList() ?? const [];
      return added.isNotEmpty && added.every((r) => r.$1 != null && r.$1! <= want.length && want[r.$1! - 1] == r.$3);
    default:
      return false;
  }
}

/// Whether [text], one whole line of a file, can be a line the change [change] covers: a middle line of it exactly, its first
/// line at the end, its last at the start, or (a one-line change) anywhere in it.
bool _lineOf(String text, String change) {
  final lines = change.split('\n');
  if (lines.length == 1) return text.contains(change);
  for (var i = 1; i < lines.length - 1; i++) {
    if (text == lines[i]) return true;
  }
  return text.endsWith(lines.first) || text.startsWith(lines.last);
}

/// The rows of a file dialog's change as (line number, sign, text), a row the pane wrapped joined back onto its line: a diff's
/// ` 12 -old`, ` 12 +new`, ` 12  same` ([signs]), or a new file's ` 12 text`. A wrapped row repeats the sign under a blank
/// number. When [clipped], rows before the first numbered one (the rest of a line whose start scrolled off) are skipped.
/// Null for a row that is neither.
List<(int?, String, String)>? _diffRows(List<String> rows, {required bool signs, required bool clipped}) {
  final numbered = signs ? RegExp(r'^( *)(\d+)(?: ([-+ ])(.*))?$') : RegExp(r'^( *)(\d+)(?: (.*))?$');
  final out = <(int?, String, String)>[];
  int? col; // where the sign (a diff) or the text (a new file) starts
  for (final row in rows) {
    final m = numbered.firstMatch(row);
    if (m != null) {
      col = m[1]!.length + m[2]!.length + 1;
      out.add(signs ? (int.parse(m[2]!), m[3] ?? ' ', m[4] ?? '') : (int.parse(m[2]!), '', m[3] ?? ''));
      continue;
    }
    if (col == null) {
      if (clipped || row.trim().isEmpty) continue;
      return null;
    }
    if (row.length <= col || row.substring(0, col).trim().isNotEmpty) return row.trim().isEmpty ? out : null;
    if (signs) {
      if (row[col] != out.last.$2 && !(row[col] == ' ' && out.last.$2 == ' ')) return null;
      out[out.length - 1] = (out.last.$1, out.last.$2, out.last.$3 + row.substring(col + 1));
    } else {
      out[out.length - 1] = (out.last.$1, '', out.last.$3 + row.substring(col));
    }
  }
  return out;
}

/// [s] decoded when it is a JSON string literal, else null.
String? _jsonString(String s) {
  if (!s.startsWith('"')) return null;
  try {
    final v = jsonDecode(s);
    return v is String ? v : null;
  } catch (_) {
    return null;
  }
}

/// Shell that succeeds only while the screen at [target] (already quoted) still has the dialog [region] (the app read and
/// matched it to the card a moment before: [dialogRegion], [dialogShows]) and it is the kind an answer is for: [permission]
/// wants a permission menu, else any dialog does. Otherwise it prints POCKETRIG_NO_PROMPT (no such dialog) or
/// POCKETRIG_OTHER_PROMPT (the dialog is not that one now) and fails, so no key is typed. Both read one capture. `-u`: with no
/// locale, tmux prints ❯ as `_`.
String promptCheckScript(String target, {required bool permission, required String region}) =>
    's=\$(tmux -u capture-pane -p -t $target 2>/dev/null); '
    'case "\$(printf "%s\\n" "\$s" | awk ${shQuote(promptAwk)})" in '
    'permission${permission ? '' : '|dialog'}) true;; *) echo POCKETRIG_NO_PROMPT; false;; esac && '
    'case "\$(printf "%s\\n" "\$s" | PRDIALOG=${shQuote(region)} awk ${shQuote(dialogAwk)})" in '
    'same) true;; *) echo POCKETRIG_OTHER_PROMPT; false;; esac';

/// Shell that succeeds only while the screen at [target] shows no dialog ([realDialogGrep] in its last 15 non-blank lines), so
/// a message typed in can't pick a menu's option. POCKETRIG_DIALOG when one is up, POCKETRIG_NO_SCREEN when tmux can't show it.
String noDialogScript(String target) =>
    '{ s=\$(tmux -u capture-pane -p -t $target 2>/dev/null) || { echo POCKETRIG_NO_SCREEN; false; }; } && '
    '{ ! printf "%s\\n" "\$s" | grep -v "^[[:space:]]*\$" | tail -n 15 | grep -Eiq ${shQuote(realDialogGrep)} || '
    '{ echo POCKETRIG_DIALOG; false; }; }';

/// Each session's screen text in [out] ([screensScript]'s output), by session name.
Map<String, String> screensBySession(String out) => {
      for (final c in out.split('@@screen\t').skip(1))
        if (c.indexOf('\n') case final nl when nl > 0) c.substring(0, nl): c.substring(nl + 1),
    };

/// The daemon holds a Claude permission or question ask until its turn ends when it never saw the dialog on screen
/// (a subagent's, answered by auto mode), so a seat can say "needs you" for as long as it works. Only those two
/// reasons have a dialog to look for.
bool asksWithDialog(Seat s) =>
    s.daemonAsks &&
    s.isClaude &&
    s.sessionName != null &&
    (s.needsInputReason == 'permission_prompt' || s.needsInputReason == 'selection_prompt');

/// Each session's visible screen, after `@@screen<TAB>name`.
String screensScript(Iterable<String> sessions) =>
    [for (final s in sessions) "printf '@@screen\\t%s\\n' ${shQuote(s)}; tmux capture-pane -p -t ${shQuote('=$s:')} 2>/dev/null"]
        .join('; ');

/// The sessions in [out] ([screensScript]'s output) whose screen shows no dialog.
Set<String> sessionsWithoutDialog(String out) => {
      for (final c in out.split('@@screen\t').skip(1))
        if (c.indexOf('\n') case final nl when nl > 0)
          if (noDialogOnScreen(c.substring(nl + 1))) c.substring(0, nl),
    };

/// Each session's last 80 lines with the scrollback, after `@@scroll<TAB>name`: a tile's short pane has pushed the top of a
/// long request out of the visible screen. Printed before [screensScript]'s output in one call; [scrollBySession] reads it.
String scrollScript(Iterable<String> sessions) =>
    [for (final s in sessions) "printf '@@scroll\\t%s\\n' ${shQuote(s)}; tmux capture-pane -p -S -80 -t ${shQuote('=$s:')} 2>/dev/null"]
        .join('; ');

/// The scrollback captures in [out] (the part before the first `@@screen`), by session name.
Map<String, String> scrollBySession(String out) {
  final cut = out.indexOf('@@screen\t');
  return {
    for (final c in (cut < 0 ? out : out.substring(0, cut)).split('@@scroll\t').skip(1))
      if (c.indexOf('\n') case final nl when nl > 0) c.substring(0, nl): c.substring(nl + 1),
  };
}
