import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;
import 'dart:typed_data';
import 'dart:ui' show AppExitResponse;

import 'package:crypto/crypto.dart' show sha256;
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_pty/flutter_pty.dart';

import '../api/openrig_client.dart';
import '../data/prompt_screen.dart' show dialogRegion, dialogShows, fileDialogHidden, fileLines, noDialogScript, overwriteNeedsFile, promptAwk, promptCheckScript, realDialogGrep, ShownPrompt, ShownWrite;
export '../data/prompt_screen.dart' show ShownPrompt, ShownQuestion;
import '../data/projects.dart';
import '../models.dart';
import '../ssh/ssh_exec.dart';
import '../ssh/ssh_log.dart';

/// A live terminal, whichever way it is connected.
abstract class TerminalTransport {
  /// Shown under the title, e.g. "ssh · homelab · impl@conveyor".
  String get label;

  Stream<String> get output;

  /// Raw bytes as the terminal emulator produced them (keys, paste, …).
  void sendRaw(String data);

  void resize(int cols, int rows) {}

  Future<void> close();
}

/// The connection under a terminal dropped (not: its program ended). The terminal can be opened again.
class TerminalLost implements Exception {
  const TerminalLost(this.host);
  final String host;
  @override
  String toString() => 'Lost the SSH connection to $host.';
}

/// [command] in the user's login shell, for sshd to run in a pty. Not typed into an interactive shell: that waited for
/// .zshrc (often half a second and more) and showed the command. PATH is the login files' plus Homebrew's, as
/// [SshExec.runLogin] has it; where tmux still isn't on it, the interactive shell's PATH is used after all.
/// `sh` on the outside, so a login shell that isn't POSIX (fish) only gets words it knows.
///
/// Quoted without backslashes ([shQuote] escapes with one): three quotings deep, fish would read them its own way.
String loginTerminalCommand(String command) {
  String q(String s) => "'${s.replaceAll("'", "'\"'\"'")}'";
  final inner = 'command -v tmux >/dev/null 2>&1 || exec "\$SHELL" -lic ${q(command)}; $command';
  final outer = 'PATH="\$PATH:/opt/homebrew/bin:/usr/local/bin"; SHELL="\${SHELL:-/bin/sh}"; export PATH SHELL; '
      'exec "\$SHELL" -lc ${q(inner)}';
  return 'exec sh -c ${q(outer)}';
}

/// SSH over Tailscale: a pty on the computer's shared connection ([sshPool]), so a terminal or a tile opens without a
/// connect, key exchange and login of its own.
class SshTerminal implements TerminalTransport {
  SshTerminal._(this._client, this._session, this._slot, this._host, this.label);

  final SSHClient _client;
  final void Function() _slot; // the shell's place among the connection's channels (sshd counts it with the execs)
  final SSHSession _session;
  final String _host;
  @override
  final String label;
  bool _closed = false;

  /// [command] is an `exec …` line run by the login shell ([loginTerminalCommand]); with [typed] it is typed into an
  /// interactive one instead, which stays when the command ends.
  static Future<TerminalTransport> connect(
    Host host, {
    String? command,
    bool typed = false,
    required String label,
    int cols = 80,
    int rows = 24,
  }) async {
    if (host.isLocal) return LocalTerminal.start(command: command, label: label.replaceFirst('ssh · ', ''), cols: cols, rows: rows);
    final pty = SSHPtyConfig(width: cols, height: rows);
    final (client, (session, slot)) = await SshLog.instance.track(
      host,
      'shell ${cols}x$rows${command == null ? '' : ' → $command'}',
      () => sshPool.openChannel<(SSHSession, void Function())>(host, (c) async {
        final slot = await takeSlot(c);
        try {
          final opening = command == null || typed ? c.shell(pty: pty) : c.execute(loginTerminalCommand(command), pty: pty);
          final session = await opening.timeout(const Duration(seconds: 15), onTimeout: () {
            opening.then(endSession, onError: (Object _) {}); // it may still open: nobody would close it
            unawaited(sshPool.failed(c)); // a dead link: dropped, so the next try connects
            throw TimeoutException('No answer from ${host.name}', const Duration(seconds: 15));
          });
          session.done.then((_) => slot(), onError: (_) => slot());
          return (session, slot);
        } catch (_) {
          slot();
          rethrow;
        }
      }),
      show: (_) => '<interactive>',
    );
    if (command != null && typed) session.write(Uint8List.fromList(utf8.encode('$command\n')));
    return SshTerminal._(client, session, slot, host.name, label);
  }

  /// Ends with a [TerminalLost] error when the connection went, without one when the program ended.
  @override
  late final Stream<String> output = _session.stdout.cast<List<int>>().transform(const Utf8Decoder(allowMalformed: true)).transform(
      StreamTransformer.fromHandlers(
          handleError: (e, s, sink) => _client.isClosed ? null : sink.addError(e, s),
          handleDone: (sink) {
            if (_client.isClosed && !_closed) sink.addError(TerminalLost(_host));
            sink.close();
          }));

  @override
  void sendRaw(String data) =>
      _session.write(Uint8List.fromList(utf8.encode(data)));

  @override
  void resize(int cols, int rows) => _session.resizeTerminal(cols, rows);

  /// Closes the channel (tmux detaches) and gives the connection back.
  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    endSession(_session);
    _slot();
    sshPool.release(_client);
  }
}

/// A login shell on this machine in a pty (desktop): the same command the
/// SSH terminal types, run without SSH.
class LocalTerminal implements TerminalTransport {
  LocalTerminal._(this._pty, this.label) : output = _pty.output.cast<List<int>>().transform(const Utf8Decoder(allowMalformed: true)).asBroadcastStream();

  final Pty _pty;
  @override
  final String label;
  @override
  final Stream<String> output;
  static LocalTerminal start({String? command, required String label, int cols = 80, int rows = 24}) {
    final env = Platform.environment;
    final pty = Pty.start(env['SHELL'] ?? '/bin/zsh',
        arguments: ['-l', if (command != null) ...['-c', command]],
        workingDirectory: env['HOME'],
        // A Finder-launched app has a bare PATH; the login shell adds the rest.
        environment: {'PATH': '${env['PATH'] ?? '/usr/bin:/bin'}:/opt/homebrew/bin:/usr/local/bin'},
        columns: cols,
        rows: rows);
    // Quitting with a terminal open would leave its `tmux attach` running, holding the agent's window at this size.
    _onExit ??= AppLifecycleListener(onExitRequested: () async {
      for (final t in [..._open]) {
        await t.close();
      }
      return AppExitResponse.exit;
    });
    return LocalTerminal._(pty, label).._addOpen();
  }

  static final Set<LocalTerminal> _open = {};
  static AppLifecycleListener? _onExit;
  void _addOpen() => _open.add(this);

  @override
  void sendRaw(String data) => _pty.write(Uint8List.fromList(utf8.encode(data)));

  @override
  void resize(int cols, int rows) => _pty.resize(rows, cols);

  @override
  Future<void> close() async {
    _open.remove(this);
    _pty.kill();
  }
}

/// What a terminal screen opens.
sealed class TerminalTarget {
  const TerminalTarget();
  String get title;
}

class SeatTarget extends TerminalTarget {
  const SeatTarget(this.rigName, this.seat);
  final String rigName;
  final Seat seat;
  @override
  String get title => seatTitle(rigName, seat);
}

class ProjectShellTarget extends TerminalTarget {
  const ProjectShellTarget(this.path);
  final String path;
  @override
  String get title => '${path.split('/').where((p) => p.isNotEmpty).lastOrNull ?? path} · shell';
}

/// The daemon's attach command, if it is a plain `tmux …` line. It arrives over
/// unauthenticated HTTP and runs in a shell, so anything with shell syntax
/// (`;`, `|`, `$`, backticks, redirects, newlines) is refused.
String? safeAttachCommand(String? cmd) =>
    cmd != null && RegExp(r"^tmux [A-Za-z0-9 _@./:=%,+'-]+$").hasMatch(cmd) ? cmd : null;

/// [cmd] with tmux told the terminal speaks UTF-8 (`tmux -u …`). Our SSH shell sends no LANG, so on a host whose login shell
/// sets none, a bare `tmux attach` assumes ASCII and draws every ⎿ ✻ ✔ as `_`. The pane's own bytes are fine; the client is not.
String tmuxUtf8(String cmd) => cmd.startsWith('tmux ') && !cmd.startsWith('tmux -u ') ? 'tmux -u ${cmd.substring(5)}' : cmd;

/// The shell line that attaches to [seat]'s tmux session (the daemon's attach command when it is a plain one), or null when
/// it has no session.
String? seatAttachCommand(Seat seat) {
  final session = seat.sessionName;
  final attach = safeAttachCommand(seat.tmuxAttachCommand) ?? (session != null ? 'tmux attach -t ${shQuote('=$session')}' : null);
  return attach == null ? null : 'exec ${tmuxUtf8(attach)}';
}

/// Tests replace this to show a canned terminal.
@visibleForTesting
Future<TerminalTransport> Function(Host host, TerminalTarget target)? debugOpenTerminal;

/// A seat opens as SSH + `tmux attach`, a project shell as an SSH login shell (which stays where there is no tmux).
/// [cols] x [rows] is the size it opens at, so tmux draws once: opened at 80x24 it drew twice, and reflowed the agent's window.
Future<TerminalTransport> openTerminal(Host host, TerminalTarget target, {int cols = 80, int rows = 24}) async {
  if (debugOpenTerminal != null) return debugOpenTerminal!(host, target);
  switch (target) {
    case SeatTarget(:final seat):
      final session = seat.sessionName;
      final attach = seatAttachCommand(seat);
      if (attach == null) {
        throw OpenRigException('This agent has no tmux session to attach to.');
      }
      return SshTerminal.connect(host,
          command: attach, label: 'ssh · ${host.name} · ${session ?? seat.logicalId}', cols: cols, rows: rows);
    case ProjectShellTarget(:final path):
      return SshTerminal.connect(host,
          command: projectShellCommand(path), typed: true, label: 'ssh · ${host.name} · $path', cols: cols, rows: rows);
  }
}

/// One answer to a seat's prompt: the tmux key that gives it.
enum SeatAnswer {
  allowOnce('1'),
  allowAlways('2'),
  deny('Escape'),

  /// Turns down a question menu rather than a permission request.
  decline('Escape'),

  /// Allows, picking the menu's own "Yes, and switch to auto mode" when it has one ([AutoOptionKey]); else allows once.
  allowAuto('1');

  const SeatAnswer(this.tmuxKey);
  final String tmuxKey;

  /// What [tmuxPressCommand] presses for this answer.
  Object get step => this == allowAuto ? const AutoOptionKey() : tmuxKey;
}

/// The permission menu's "Yes, and switch to auto mode" (Claude Code 2.1.247+ offers it on Bash asks): it allows and switches
/// in one key, with no Shift+Tab after it for the next ask to race. Pressed by its number on screen; "1" (allow once) without it.
class AutoOptionKey {
  const AutoOptionKey();
}

/// Answers a seat's prompt without opening a terminal screen: `tmux send-keys` over SSH, only into the dialog the card showed
/// ([shown]): see [answerPrompt].
Future<void> answerSeat(Host host, Seat seat, SeatAnswer answer, ShownPrompt? shown) =>
    answerPrompt(host, seat, [answer.step], shown, question: answer == SeatAnswer.decline);

/// Presses [steps] into a seat's permission prompt, or its question menu when [question], only into the dialog the card
/// showed ([shown]). A card can outlive its prompt: its "1" would land in the chat box, or answer a newer prompt the person
/// never saw. The screen is read first and its dialog matched whole to the card ([dialogShows]); the keys then go in the same
/// shell list as a check that the dialog is still exactly that one ([promptCheckScript]). With nothing to match it by (a card
/// that named no request, a plan approval, or a Codex seat, whose prompts aren't read yet), nothing is typed.
Future<void> answerPrompt(Host host, Seat seat, List<Object> steps, ShownPrompt? shown, {required bool question}) async {
  final what = question ? 'question' : 'permission prompt';
  if (!seat.isClaude) {
    throw OpenRigException('Answer ${seat.logicalId} in its terminal: the app can\'t yet tell which ${seat.runtime ?? 'agent'} '
        '$what is open there. Nothing was typed.');
  }
  final session = seat.sessionName;
  if (shown == null || session == null) {
    // A subagent's request, a plan approval, or one the log hasn't caught up with: the card can't name what the dialog shows.
    throw OpenRigException('Answer this in ${seat.logicalId}\'s terminal: the card can\'t name the exact request on its screen '
        '(a subagent\'s, a plan approval, or one its log hasn\'t shown yet). Nothing was typed.');
  }
  // After a marker (a login shell's profile can print first): the dialog's kind (the watcher's rule, [promptAwk]), then the screen.
  final out = await SshExec.use(host, (ssh) => ssh.runLogin('tmux has-session -t ${shQuote('=$session')} 2>/dev/null || '
      '{ echo POCKETRIG_NO_SESSION; exit 0; }; s=\$(tmux -u capture-pane -p -t ${tmuxTarget(session, pane: seat.tmuxPane)} 2>/dev/null) || '
      '{ echo POCKETRIG_NO_SCREEN; exit 0; }; echo $_lookMark; printf "%s\\n" "\$s" | awk ${shQuote(promptAwk)}; printf "%s\\n" "\$s"'));
  if (out.contains('POCKETRIG_NO_SESSION')) throw OpenRigException('No tmux session $session on ${host.name}. Nothing was typed.');
  if (out.contains('POCKETRIG_NO_SCREEN')) throw OpenRigException('Couldn\'t read ${seat.logicalId}\'s screen, so nothing was typed.');
  final at = out.indexOf('$_lookMark\n');
  if (at < 0) throw OpenRigException('Couldn\'t read ${seat.logicalId}\'s screen, so nothing was typed.');
  final look = out.substring(at + _lookMark.length + 1);
  final nl = look.indexOf('\n');
  final kind = nl < 0 ? look.trim() : look.substring(0, nl).trim();
  final screen = nl < 0 ? '' : look.substring(nl + 1);
  final region = dialogRegion(screen);
  if (region == null || !(kind == 'permission' || (question && kind == 'dialog'))) {
    throw OpenRigException('That $what was already answered: ${seat.logicalId} isn\'t showing it now. Nothing was typed.');
  }
  if (fileDialogHidden(region, shown)) {
    throw OpenRigException('Part of this change is hidden on ${seat.logicalId}\'s screen: answer it in the terminal. Nothing was typed.');
  }
  // An overwrite that shows only its hunks is matched against the file as it is now, and the keys go only if the file is
  // still that file.
  String? fileCheck;
  List<String>? file;
  if (shown is ShownWrite && overwriteNeedsFile(region, shown)) {
    final (lines, hash) = await _readFile(host, seat, shown.path);
    file = lines;
    fileCheck = '{ [ "\$(${_hashOf(shQuote(shown.path))})" = $hash ] || { echo POCKETRIG_OTHER_PROMPT; false; }; }';
  }
  if (!dialogShows(region, shown, cwd: seat.cwd, file: file)) throw _noMatch(seat, what);
  await pressSeatKeys(host, seat, steps,
      check: (t) => [promptCheckScript(t, permission: !question, region: region), if (fileCheck != null) fileCheck].join(' && '), what: what);
}

/// Shell printing the SHA-256 of the file at [quoted] (a shell word), hex, or nothing when it can't: shasum on macOS,
/// sha256sum where only coreutils has it.
String _hashOf(String quoted) => '( shasum -a 256 || sha256sum ) < $quoted 2>/dev/null | cut -c1-64';

/// The largest file [answerPrompt] reads to check an overwrite.
const _maxFileBytes = 1048576;

/// The file at [path] on [host], as it is now, as lines ([fileLines]) and its SHA-256 (hex): an overwrite's dialog is checked
/// against it. The path goes in as one quoted shell word; the content comes back as base64.
Future<(List<String>, String)> _readFile(Host host, Seat seat, String path) async {
  final name = path.split('/').last;
  final unread = OpenRigException('Couldn\'t read $name on ${host.name} to check this change: answer it in ${seat.logicalId}\'s '
      'terminal. Nothing was typed.');
  // A relative path would be read from the login shell's home folder, not the seat's.
  if (!path.startsWith('/')) throw unread;
  final f = shQuote(path);
  final out = await SshExec.use(host, (ssh) => ssh.runLogin('[ -f $f ] && [ -r $f ] && [ \$((\$(wc -c < $f))) -le $_maxFileBytes ] && '
      'h=\$(${_hashOf(f)}) && [ \${#h} -eq 64 ] && echo $_fileMark && echo "\$h" && base64 < $f'));
  final at = out.indexOf('$_fileMark\n');
  if (at < 0) throw unread;
  final rest = out.substring(at + _fileMark.length + 1);
  final nl = rest.indexOf('\n');
  final hash = nl < 0 ? '' : rest.substring(0, nl).trim();
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)) throw unread;
  final List<String>? lines;
  final String read;
  try {
    final bytes = base64.decode(rest.substring(nl + 1).replaceAll(RegExp(r'\s'), ''));
    // The host hashed and sent the file in two reads: the bytes compared are the ones hashed here, and they must be the ones
    // the host hashed, or the file changed in between.
    read = sha256.convert(bytes).toString();
    lines = fileLines(utf8.decode(bytes));
  } on FormatException {
    throw unread;
  }
  if (read != hash || lines == null) throw unread;
  return (lines, read);
}

/// Opens [_readFile]'s result: everything a login shell printed before it is not the file's.
const _fileMark = 'POCKETRIG_FILE_5f3a';

/// Opens the result of [answerPrompt]'s look at the pane: everything a login shell printed before it is not the pane's.
const _lookMark = 'POCKETRIG_LOOK_5f3a';

OpenRigException _noMatch(Seat seat, String what) => OpenRigException(
    'The $what on ${seat.logicalId}\'s screen doesn\'t match this card: check its terminal before answering. Nothing was typed.');

/// Text typed into a menu's "Type something" field, then Enter. It goes in as
/// input like the menu's digits: `api.send` is message delivery, which wraps
/// the words in an envelope and refuses them (409 `target_needs_input`) while the daemon sees the seat at a menu.
class TypedAnswer {
  const TypedAnswer(this.text);
  final String text;
  @override
  bool operator ==(Object other) => other is TypedAnswer && other.text == text;
  @override
  int get hashCode => text.hashCode;
  @override
  String toString() => 'TypedAnswer($text)';
}

/// The `-t` target for keys sent to [session]: the exact [pane] when one is known (a loose agent's own pane, which may not be
/// its session's active one), else `=session:`, whose `=` matches the name exactly (a bare name prefix-matches, so a gone `dev`
/// would answer `dev2`) and whose `:` is the session's active pane. Every keystroke into a host goes through this one rule.
String tmuxTarget(String session, {String? pane}) => shQuote(pane ?? '=$session:');

/// Shell that succeeds when tmux pane [pane] (`%4`) is still in [session]. A `%N` is only unique within one tmux server run: after a
/// restart it can be another session's pane, and keys sent to it would land in the wrong agent or a shell.
String tmuxPaneInSession(String session, String pane) =>
    '[ "\$(tmux display-message -p -t ${shQuote(pane)} \'#{session_name}\' 2>/dev/null)" = ${shQuote(session)} ] || '
    '{ echo ${shQuote('(pane $pane is no longer in session $session)')}; false; }';

/// [text] as one bracketed paste into [target], in a tmux buffer of its own: one tmux server holds every send's buffer, so a shared
/// name would let two sends at once paste each other's text. `-d` frees it after a good paste; a failed one deletes it here.
String _pasteCommand(String text, String target) {
  final b = 'pocketrig-send-${base64Url.encode(List.generate(9, (_) => Random.secure().nextInt(256)))}';
  return 'printf %s ${shQuote(text)} | tmux load-buffer -b $b - && '
      '{ tmux paste-buffer -p -d -b $b -t $target || { tmux delete-buffer -b $b 2>/dev/null; false; }; }';
}

/// The `tmux send-keys` commands for [steps] (key names, or a [TypedAnswer]
/// typed literally and submitted), a beat apart.
String tmuxPressCommand(String session, List<Object> steps, {String? pane}) {
  final target = tmuxTarget(session, pane: pane);
  return steps
      .expand((s) => s is AutoOptionKey
          ? [
              // Only an option line that starts "N. Yes, and switch to auto mode", after the menu's own "1." (a reset): the
              // command shown above the menu can hold any text, and pressing a look-alike could be "don't ask again". Else 1.
              // In braces: a bare `;` would end the caller's `guard && ... &&` list, and the key would go whatever the guards said.
              '{ k=\$(tmux -u capture-pane -p -t $target | grep -v "^[[:space:]]*\$" | tail -n 15 | awk ${shQuote(
                  r'/^[[:space:]]*(❯[[:space:]]*)?1\. /{k=""} '
                  r'/^[[:space:]]*(❯[[:space:]]*)?[1-9]\. Yes, and switch to auto mode/{sub(/^[^0-9]*/, ""); k=substr($0, 1, 1)} '
                  r'END{print k}')}); '
                  'tmux send-keys -t $target "\${k:-1}"; }',
            ]
          : s is TypedAnswer
          ? [
              // Several lines go in as one bracketed paste: typed with raw newlines, Claude's input would submit at the first.
              if (s.text.contains('\n')) _pasteCommand(s.text, target) else
                'tmux send-keys -t $target -l -- ${shQuote(s.text)}',
              'tmux send-keys -t $target Enter',
            ]
          : ['tmux send-keys -t $target ${shQuote(s as String)}'])
      .join(' && sleep 0.3 && ');
}

/// Presses tmux [keys] in a seat's pane one at a time, a beat apart, so a
/// menu sees each press (a question menu moves on after a digit). A
/// [TypedAnswer] among them is typed, then submitted. [check] (given the quoted target) is shell that must pass first, in the
/// same `&&` list as the keys: [promptCheckScript] for an answer ([answerPrompt]), [noDialogScript] for a message. [what] names
/// the prompt in its errors.
Future<void> pressSeatKeys(Host host, Seat seat, List<Object> keys, {String Function(String target)? check, String what = 'prompt'}) async {
  final session = seat.sessionName;
  if (session == null) throw OpenRigException('This agent has no session to answer.');
  await SshExec.use(host, (ssh) async {
    // `=name` matches the session exactly: a bare name prefix-matches, so a
    // gone `dev@app` would answer `dev@app-2`. has-session fails loudly first,
    // because send-keys to a missing `=name:` doesn't.
    final pane = seat.tmuxPane;
    // POCKETRIG_READY is printed once the session (and pane) check has passed, just before the first key: a result with it but
    // without POCKETRIG_SENT means keys may have been typed, so the caller must not send again on its own.
    final guard = check == null ? '' : '{ ${check(tmuxTarget(session, pane: pane))}; } && ';
    final script = '${tmuxHasSession(session)} && ${pane == null ? '' : '${tmuxPaneInSession(session, pane)} && '}$guard'
        'echo POCKETRIG_READY && ${tmuxPressCommand(session, keys, pane: pane)} && echo POCKETRIG_SENT';
    final String out;
    var started = false;
    try {
      out = await ssh.runLogin(script, onStarted: () => started = true);
    } catch (e) {
      // A channel that never opened ran nothing: the error stands and a retry is safe.
      if (!started) rethrow;
      // The command was handed to the host and the connection then failed: it may have run to the end.
      throw OpenRigException('The connection to ${host.name} dropped while sending; it may have arrived: $e', maybeSent: true);
    }
    if (out.contains('POCKETRIG_SENT')) return;
    if (out.contains('POCKETRIG_NO_PROMPT')) {
      throw OpenRigException('That $what was already answered: ${seat.logicalId} isn\'t showing it now. Nothing was typed.');
    }
    if (out.contains('POCKETRIG_OTHER_PROMPT')) {
      throw _noMatch(seat, what);
    }
    if (out.contains('POCKETRIG_DIALOG')) {
      throw OpenRigException('${seat.logicalId} is showing a prompt: answer it before you send a message. Nothing was typed.');
    }
    if (out.contains('POCKETRIG_NO_SCREEN')) {
      throw OpenRigException('Couldn\'t read ${seat.logicalId}\'s screen, so nothing was typed.');
    }
    if (out.contains('POCKETRIG_READY')) {
      throw OpenRigException('No confirmation from ${host.name}; it may have arrived. Check before you send again.', maybeSent: true);
    }
    throw OpenRigException('No tmux session $session on ${host.name}: ${out.trim()}');
  });
}

/// Scrolls tmux [session]'s pane through its history: [lines] up (positive,
/// entering copy mode) or down (`-e` leaves copy mode at the bottom). Prints
/// 1 while the pane is still in copy mode, 0 once it's back to live.
String tmuxScrollCommand(String session, int lines) {
  final t = shQuote('=$session:');
  final move = lines > 0
      ? 'tmux copy-mode -e -t $t && tmux send-keys -t $t -X -N $lines scroll-up'
      : 'tmux send-keys -t $t -X -N ${-lines} scroll-down';
  return '$move 2>/dev/null; tmux display -p -t $t \'#{pane_in_mode}\'';
}

/// Leaves copy mode in tmux [session]'s pane, so typing reaches the program again.
String tmuxCancelCopyMode(String session) => 'tmux send-keys -t ${shQuote('=$session:')} -X cancel 2>/dev/null; true';

/// Shell that succeeds when tmux has [session] exactly. Otherwise it prints
/// tmux's error and the sessions the host does have, for the error message.
String tmuxHasSession(String session) =>
    'tmux has-session -t ${shQuote('=$session')} 2>&1 || '
    '{ echo "(sessions here: \$(tmux ls -F \'#S\' 2>&1 | tr \'\\n\' \' \'))"; false; }';

/// Cycles a Claude seat's live mode with Shift+Tab until its footer says
/// `auto mode on`. Stops, without pressing, if a permission menu is up
/// (Shift+Tab there picks an option).
// shortcut: matches Claude Code's footer text (2.1.x); if a release renames it, this fails loudly rather than guessing.
Future<void> switchSeatToAuto(Host host, Seat seat) async {
  final session = seat.sessionName;
  if (session == null) throw OpenRigException('This agent has no session to switch.');
  await SshExec.use(host, (ssh) async {
    final out = await ssh.runLogin(autoSwitchScript(session, pane: seat.tmuxPane));
    if (out.contains('POCKETRIG_AUTO')) return;
    throw OpenRigException(out.contains('POCKETRIG_PROMPT')
        ? '${seat.logicalId} asked another permission first; answer it, then switch.'
        : out.contains('POCKETRIG_STUCK')
            ? 'Shift+Tab didn\'t change ${seat.logicalId}\'s mode; its terminal may be busy. Check it and try again.'
            : out.contains('POCKETRIG_NOAUTO')
                ? 'Auto isn\'t in ${seat.logicalId}\'s Shift+Tab modes; it may be off for this account or by settings.'
                : 'No tmux session $session on ${host.name}: ${out.trim()}');
  });
}

/// The shell [switchSeatToAuto] runs on the host; prints POCKETRIG_AUTO,
/// _PROMPT, _STUCK or _NOAUTO.
@visibleForTesting
String autoSwitchScript(String session, {String? pane}) {
  final t = tmuxTarget(session, pane: pane);
  return 'tmux has-session -t ${shQuote('=$session')} 2>&1 || exit; '
      '${pane == null ? '' : '${tmuxPaneInSession(session, pane)} || exit; '}'
      // A pane scrolled back in copy mode takes the keys itself: Claude would never see them.
      '[ "\$(tmux display -p -t $t \'#{pane_in_mode}\' 2>/dev/null)" = 1 ] && tmux send-keys -t $t -X cancel 2>/dev/null; '
      // The footer is what follows the input box's bottom rule; conversation text sits above it.
      'look() { pane=\$(tmux -u capture-pane -p -t $t); '
      'foot=\$(printf "%s\\n" "\$pane" | awk \'/^─/{f="";next}{f=f \$0 "\\n"}END{printf "%s",f}\'); }; '
      // A dialog (a permission prompt, a question menu, the trust dialog) is open: the same rule as the send guard's. The last 15
      // non-blank lines, so an old dialog scrolled up the conversation, or the blank rows under the box, don't decide it.
      'dialog() { printf "%s\\n" "\$pane" | grep -v "^[[:space:]]*\$" | tail -n 15 | grep -Eiq ${shQuote(realDialogGrep)}; }; '
      'for i in 0 1 2 3 4 5 6; do '
      'look; w=0; '
      // A menu just answered can take a moment to close: wait up to 2 s before calling it a new ask.
      'while ! case "\$foot" in *"auto mode on"*) true;; *) false;; esac && dialog && [ \$w -lt 20 ]; do sleep 0.1; w=\$((w+1)); look; done; '
      'case "\$foot" in *"auto mode on"*) echo POCKETRIG_AUTO; exit;; esac; '
      'dialog && { echo POCKETRIG_PROMPT; exit; }; '
      '[ \$i = 6 ] && break; '
      // Each press is seen on screen before the next: a slow redraw read as "unchanged" would press past Auto.
      'was=\$foot; tmux send-keys -t $t BTab; w=0; '
      'while look; [ "\$foot" = "\$was" ] && [ \$w -lt 20 ]; do sleep 0.1; w=\$((w+1)); done; '
      '[ "\$foot" = "\$was" ] && { echo POCKETRIG_STUCK; exit; }; '
      'done; echo POCKETRIG_NOAUTO';
}
