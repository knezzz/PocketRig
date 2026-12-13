import '../models.dart';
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

/// Prints `same` when each piece of the prompt a card showed (environment PRSHOWN1, PRSHOWN2, …: [permissionPieces]) is in the live dialog on
/// the screen, else `other`. The live dialog runs from the last solid rule above the lowest "1." option to the bottom (the
/// whole screen when that rule has scrolled off): the conversation above it can quote the same command, as an answered ask's
/// does. Blanks, box sides and markdown marks are dropped on both sides, so text wrapped at any pane width still matches.
/// No POSIX classes: mawk lacks them.
const shownAwk = r'''
{ l = $0; gsub(/│/, "", l); line[++n] = l }
END {
  for (i = n; i > 0; i--) if (line[i] ~ /^[ \t]*(❯[ \t]*)?1\.[ \t]/) break
  if (i == 0) { print "other"; exit }
  for (s = i; s > 0; s--) if (line[s] ~ /^[ \t]*──────────(─)*[ \t]*$/) break
  t = ""
  for (j = s + 1; j <= n; j++) t = t line[j]
  gsub(/[ \t\r`*]/, "", t)
  for (k = 1; ("PRSHOWN" k) in ENVIRON; k++) if (index(t, ENVIRON["PRSHOWN" k]) == 0) { print "other"; exit }
  print (k > 1 ? "same" : "other")
}
''';

/// [text] as [shownAwk] compares it: no blanks or markdown marks, cut to its first 40 characters (a short pane still shows
/// those; a longer piece would only add places for the screen to differ, as a truncated line).
String shownPiece(String text) {
  final t = text.replaceAll(RegExp(r'[ \t\r\n`*]'), '');
  return String.fromCharCodes(t.runes.take(40));
}

/// What a permission card showed, as [shownAwk]'s pieces: its command's first line, or for a file the file's name (the log
/// has the full path, the dialog the path from the project). Null when the card named no tool: it showed no request to match.
List<String>? permissionPieces(String? tool, String detail) {
  final first = detail.trim().split('\n').first.trim();
  if (tool == null || first.isEmpty) return null;
  final file = !first.contains(RegExp(r'\s')) && first.contains('/') && !first.contains('://');
  return [shownPiece(file ? first.split('/').where((p) => p.isNotEmpty).last : first)];
}

/// What a question card showed, as [shownAwk]'s pieces: the first question's text and its first option, which the menu opens on.
List<String> questionPieces(String question, String firstOption) => [shownPiece(question), shownPiece(firstOption)];

/// Shell that succeeds only while the screen at [target] (already quoted) has the dialog an answer is for, and it is the one
/// the card showed ([shown], from [permissionPieces] or [questionPieces]). [permission] wants a permission menu, else any dialog
/// does. Otherwise it prints POCKETRIG_NO_PROMPT (no such dialog) or POCKETRIG_OTHER_PROMPT (another one) and fails, so no key
/// is typed. Both read one capture. `-u`: with no locale, tmux prints ❯ as `_`.
String promptCheckScript(String target, {required bool permission, required List<String> shown}) =>
    's=\$(tmux -u capture-pane -p -t $target 2>/dev/null); '
    'case "\$(printf "%s\\n" "\$s" | awk ${shQuote(promptAwk)})" in '
    'permission${permission ? '' : '|dialog'}) true;; *) echo POCKETRIG_NO_PROMPT; false;; esac && '
    'case "\$(printf "%s\\n" "\$s" | ${[for (var i = 0; i < shown.length; i++) 'PRSHOWN${i + 1}=${shQuote(shown[i])} '].join()}'
    'awk ${shQuote(shownAwk)})" in same) true;; *) echo POCKETRIG_OTHER_PROMPT; false;; esac';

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
