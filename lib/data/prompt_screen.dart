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
      return ShownMcp(parts[1], parts.sublist(2).join('__'), mcpArgs(c.input));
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
      final dash = tool.indexOf(' - ');
      return ShownMcp(tool.substring(0, dash), tool.substring(dash + 3), d.substring(tool.length + 1, d.length - ') (MCP)'.length));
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

/// An MCP call: its server (as the call names it: `claude_ai_Context7`, `beta-two`), its tool's own name and its arguments
/// ([ShownPrompt.mcpArgs]).
class ShownMcp extends ShownPrompt {
  const ShownMcp(this.server, this.tool, this.args);
  final String server;
  final String tool;
  final String args;
}

/// A question menu: the first question's text and its options (label, description), the page the menu opens on.
class ShownQuestion extends ShownPrompt {
  const ShownQuestion(this.question, this.options);
  final String question;
  final List<(String, String?)> options;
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
bool dialogShows(String region, ShownPrompt shown, {String? cwd, List<String>? file}) {
  final lines = region.split('\n');
  final h = lines.indexWhere((l) => l.trim().isNotEmpty);
  if (h < 0) return false;
  final header = lines[h].trim();
  // The lines between the dialog's two dashed rules: the request itself. Exactly two: a command with a dashed line of its own
  // makes more, and its middle could read as another, shorter call.
  List<String>? block() {
    final rules = [for (var i = h; i < lines.length; i++) if (_dashRule.hasMatch(lines[i])) i];
    return rules.length != 2 ? null : [for (final l in lines.sublist(rules[0] + 1, rules[1])) _unbox(l)];
  }

  switch (shown) {
    case ShownCommand(:final command):
      final b = block();
      return header == 'Bash command' && b != null && b.join() == command.replaceAll('\n', '');
    case ShownEdit(:final path) || ShownWrite(:final path):
      return _fileShows(lines, h, header, shown, path, cwd, file);
    case ShownRead(:final path):
      final b = block();
      return header == 'Read file' && b != null && b.join() == 'Read($path)';
    case ShownFetch(:final url):
      final b = block()?.join();
      if (!header.startsWith('Fetch') || b == null || !b.startsWith('url: $url')) return false;
      final rest = b.substring('url: $url'.length);
      return rest.isEmpty || rest.startsWith('prompt:');
    case ShownMcp(:final server, :final tool, :final args):
      // "beta-two — Lookup Tool: (MCP)": the server, then the tool. A local server shows its own name; a claude.ai connector
      // its display name ("Context7" for claude_ai_Context7, a space for each _). No server shown, or another: no match.
      final title = h + 1 < lines.length ? lines[h + 1].trim() : '';
      final dash = title.indexOf(' — ');
      if (header != 'Tool use' || !title.endsWith('(MCP)') || dash <= 0 || title.lastIndexOf(' — ') != dash) return false;
      final shownServer = title.substring(0, dash);
      // shortcut: a local server and a claude.ai connector with the same shown name have the same title, so either card matches
      // either; split them if the dialog ever shows which it is.
      if (shownServer != server && 'claude_ai_${shownServer.replaceAll(' ', '_')}' != server) return false;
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
      // The page's header (the question tabs, on more lines in a narrow pane) up to a blank line, the question (with a bar
      // beside it when it takes several lines), then numbered options, each with its description under it. Compared without
      // spaces: the pane also breaks a long word.
      final one = lines.indexWhere(_optionOne.hasMatch, h + 1);
      if (one < 0) return false;
      String flat(String x) => x.replaceAll(RegExp(r'\s+'), '');
      final bar = RegExp(r'^\s*│');
      final gap = lines.indexWhere((l) => l.trim().isEmpty, h + 1);
      final start = gap < 0 || gap > one ? h + 1 : gap;
      // A pane too short for the menu cuts it at the top: what is left could read as another, shorter question.
      if (lines.sublist(h, start).any(bar.hasMatch)) return false;
      final asked = lines.sublist(start, one).map((l) => l.replaceFirst(bar, ''));
      if (flat(asked.join()) != flat(question)) return false;
      final shownOptions = <List<String>>[];
      for (final l in lines.sublist(one)) {
        final m = RegExp(r'^[ \t]*(?:❯[ \t]*)?(\d+)\.[ \t]+(?:\[(.)\][ \t]+)?(.*)$').firstMatch(l);
        if (m != null && int.parse(m[1]!) == shownOptions.length + 1) {
          // A key turns a box over: one already ticked in the terminal would be unticked, or sent without the card showing it.
          if ((m[2] ?? ' ') != ' ') return false;
          shownOptions.add([m[3]!]);
        } else {
          shownOptions.last.add(l);
        }
      }
      if (shownOptions.length < options.length) return false;
      for (var i = 0; i < options.length; i++) {
        // A long label wraps, and its description follows with the same indent: the label must end where a line ends, and
        // the rest must be its description, or a longer label could pass for this one.
        final label = flat(options[i].$1);
        var seen = '';
        if (!shownOptions[i].any((l) => (seen += flat(l)) == label)) return false;
        if (flat(shownOptions[i].join()) != label + flat(options[i].$2 ?? '')) return false;
      }
      return true;
  }
}

/// Whether a file dialog ([lines], its first line at [h]) is [shown]'s whole change to [path]. Each tool has its own header:
/// an Edit's is "Edit file"; a Write's "Create file" (a new file) or "Overwrite file" (a diff against the old one). The path
/// under the header is matched as shown: absolute, or relative to the session's folder [cwd]. A dialog Claude Code scrolled
/// ([fileDialogHidden]) never gets here.
bool _fileShows(List<String> lines, int h, String header, ShownPrompt shown, String path, String? cwd, List<String>? file) {
  final a = lines.indexWhere(_dashRule.hasMatch, h + 1);
  final b = a < 0 ? -1 : lines.indexWhere(_dashRule.hasMatch, a + 1);
  if (b < 0) return false;
  final p = [for (final l in lines.sublist(h + 1, a)) _unbox(l)].join().trim();
  if (!(p == path || (!p.startsWith('/') && cwd != null && _resolve(cwd, p) == path))) return false;
  final rows = lines.sublist(a + 1, b);
  List<String> linesOf(String content) => (content.endsWith('\n') ? content.substring(0, content.length - 1) : content).split('\n');
  switch (shown) {
    case ShownEdit(:final oldText, :final newText, :final all) when header == 'Edit file':
      final d = _diffRows(rows, signs: true);
      if (d == null || !d.any((r) => r.$2 != ' ') || d.any((r) => r.$2 == '…')) return false;
      final o = [for (final r in d) if (r.$2 != '+') r.$3].join('\n');
      final n = [for (final r in d) if (r.$2 != '-') r.$3].join('\n');
      if (oldText.isEmpty) return false;
      if (all) return o.contains(oldText) && o.replaceAll(oldText, newText) == n;
      // The old side with the old text put back as the new at one place it occurs is exactly the new side.
      for (var i = o.indexOf(oldText); i >= 0; i = o.indexOf(oldText, i + 1)) {
        if (o.replaceRange(i, i + oldText.length, newText) == n) return true;
      }
      return false;
    case ShownWrite(:final content) when header == 'Create file':
      final d = _diffRows(rows, signs: false);
      final want = linesOf(content);
      // Every line, in order, from the first: no more and no fewer.
      return d != null && d.length == want.length && [for (var i = 0; i < d.length; i++) d[i].$1 == i + 1 && d[i].$3 == want[i]].every((ok) => ok);
    case ShownWrite(:final content) when header == 'Overwrite file':
      // A diff against the old file. When it shows every line, its new side (added and kept rows) must be the card's content,
      // lines 1..N; when it shows only its hunks, they must be exactly the change from the [file] as it is now to the content.
      final d = _diffRows(rows, signs: true);
      final want = linesOf(content);
      if (d == null || !d.any((r) => r.$2 != ' ')) return false;
      if (!_wholeNewSide(d)) return file != null && _overwriteMatches(d, file, want);
      final kept = [for (final r in d) if (r.$2 != '-') r.$3];
      return kept.length == want.length && [for (var i = 0; i < kept.length; i++) kept[i] == want[i]].every((ok) => ok);
    default:
      return false;
  }
}

/// [rel], as a dialog shows it (relative to the session's folder, `../` and all), as an absolute path from [cwd].
String _resolve(String cwd, String rel) {
  final out = <String>[];
  for (final part in '$cwd/$rel'.split('/')) {
    if (part == '..') {
      if (out.isNotEmpty) out.removeLast();
    } else if (part.isNotEmpty && part != '.') {
      out.add(part);
    }
  }
  return '/${out.join('/')}';
}

/// Whether [region] is a file dialog Claude Code scrolled ("↑ 53 more lines"): part of the change is off the pane.
bool fileDialogHidden(String region, ShownPrompt shown) =>
    (shown is ShownEdit || shown is ShownWrite) && RegExp(r'^\s*↑ \d+ more line', multiLine: true).hasMatch(region);

/// Whether [region] is an overwrite whose diff shows only its changed part (its kept lines don't run from line 1 to the end):
/// matching it needs the file as it is now ([dialogShows]'s `file`).
bool overwriteNeedsFile(String region, ShownPrompt shown) {
  final lines = region.split('\n');
  final h = lines.indexWhere((l) => l.trim().isNotEmpty);
  if (shown is! ShownWrite || h < 0 || lines[h].trim() != 'Overwrite file') return false;
  final a = lines.indexWhere(_dashRule.hasMatch, h + 1);
  final b = a < 0 ? -1 : lines.indexWhere(_dashRule.hasMatch, a + 1);
  final d = b < 0 ? null : _diffRows(lines.sublist(a + 1, b), signs: true);
  return d != null && !_wholeNewSide(d);
}

/// A file's text as its lines, the way [_fileShows] compares them (one final newline ends the last line); null for text that
/// isn't plain lines (a carriage return), which is never matched.
List<String>? fileLines(String text) =>
    text.contains('\r') ? null : (text.endsWith('\n') ? text.substring(0, text.length - 1) : text).split('\n');

/// Whether an overwrite's diff rows [d] (hunks split by `…` rows) are exactly the change from [old] (the file now) to [want]
/// (the card's content). Claude Code numbers a removed row by its old line and a kept or added row by its new line. Every row
/// must be that line of both sides, and every stretch no hunk shows must be the same lines in both: then [want] is [old]
/// with the dialog's hunks applied, and nothing else.
bool _overwriteMatches(List<(int?, String, String)> d, List<String> old, List<String> want) {
  if (!d.any((r) => r.$2 == '-' || r.$2 == '+')) return false;
  final hunks = <List<(int?, String, String)>>[[]];
  for (final r in d) {
    if (r.$2 == '…') {
      hunks.add([]);
    } else {
      hunks.last.add(r);
    }
  }
  // The same lines in both, [count] of them, from old line [o] and new line [n] (1-based).
  bool same(int o, int n, int count) {
    if (count < 0 || o - 1 + count > old.length || n - 1 + count > want.length) return false;
    for (var i = 0; i < count; i++) {
      if (old[o - 1 + i] != want[n - 1 + i]) return false;
    }
    return true;
  }

  var o = 1, n = 1; // the next line of each side no row has covered yet
  for (final hunk in hunks) {
    if (hunk.isEmpty || hunk.first.$1 == null) return false;
    // The stretch before the hunk is unchanged, so it is as long on both sides.
    final gap = hunk.first.$2 == '-' ? hunk.first.$1! - o : hunk.first.$1! - n;
    if (!same(o, n, gap)) return false;
    o += gap;
    n += gap;
    for (final (number, sign, text) in hunk) {
      switch (sign) {
        case ' ' when number == n && o <= old.length && n <= want.length && old[o - 1] == text && want[n - 1] == text:
          o++;
          n++;
        case '-' when number == o && o <= old.length && old[o - 1] == text:
          o++;
        case '+' when number == n && n <= want.length && want[n - 1] == text:
          n++;
        default:
          return false;
      }
    }
  }
  return old.length - (o - 1) == want.length - (n - 1) && same(o, n, old.length - (o - 1));
}

/// Whether a diff's rows show the whole new file: its kept and added rows run 1..N with no gap, and fewer than the 3 kept
/// lines a diff shows after its last change follow it (with 3, more of the file may be below, unshown).
bool _wholeNewSide(List<(int?, String, String)> d) {
  final kept = [for (final r in d) if (r.$2 != '-') r];
  final tail = d.reversed.takeWhile((r) => r.$2 == ' ').length;
  return tail < 3 && [for (var i = 0; i < kept.length; i++) kept[i].$1 == i + 1].every((ok) => ok);
}

/// The rows of a file dialog's change as (line number, sign, text), a row the pane wrapped joined back onto its line: a diff's
/// ` 12 -old`, ` 12 +new`, ` 12  same` ([signs]), or a new file's ` 12 text`. A wrapped row repeats the sign under a blank
/// number. A blank row may only end it: rows after a blank one refuse (null).
/// Null for a row that is neither.
List<(int?, String, String)>? _diffRows(List<String> rows, {required bool signs}) {
  final numbered = signs ? RegExp(r'^( *)(\d+)(?: ([-+ ])(.*))?$') : RegExp(r'^( *)(\d+)(?: (.*))?$');
  final out = <(int?, String, String)>[];
  int? col; // where the sign (a diff) or the text (a new file) starts
  var ended = false; // a blank row after the rows: only blank rows may follow it
  for (final row in rows) {
    if (row.trim().isEmpty) {
      ended = col != null;
      continue;
    }
    if (ended) return null;
    // A diff's hunks are split by a row of `...`.
    if (signs && row.trim() == '...' && out.isNotEmpty && out.last.$2 != '…') {
      out.add((null, '…', ''));
      col = null;
      continue;
    }
    final m = numbered.firstMatch(row);
    if (m != null) {
      col = m[1]!.length + m[2]!.length + 1;
      out.add(signs ? (int.parse(m[2]!), m[3] ?? ' ', m[4] ?? '') : (int.parse(m[2]!), '', m[3] ?? ''));
      continue;
    }
    if (col == null || out.last.$1 == null || row.length <= col || row.substring(0, col).trim().isNotEmpty) return null;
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
