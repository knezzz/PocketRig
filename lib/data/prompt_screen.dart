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

/// Shell that succeeds only while the screen at [target] (already quoted) has the dialog an answer is for: [permission] wants
/// a permission menu, else any dialog does. Otherwise it prints POCKETRIG_NO_PROMPT and fails, so no key is typed.
/// `-u`: with no locale, tmux prints ❯ as `_`.
String promptCheckScript(String target, {required bool permission}) =>
    'case "\$(tmux -u capture-pane -p -t $target 2>/dev/null | awk ${shQuote(promptAwk)})" in '
    'permission${permission ? '' : '|dialog'}) true;; *) echo POCKETRIG_NO_PROMPT; false;; esac';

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
