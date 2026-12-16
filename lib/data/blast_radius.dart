import 'package:flutter/foundation.dart' show visibleForTesting;

import '../models.dart' show Host;
import '../ssh/ssh_exec.dart';
import 'projects.dart' show shQuote, shellDir;

/// What a risky Bash command would touch, measured on the agent's host without running the command.
///
/// The command text is only ever PARSED here. What runs on the host is one of the fixed scripts below, with the parsed
/// paths and refs as separate, single-quoted arguments (`sh -c '<fixed script>' sh 'arg' 'arg'`). Anything the parser can't
/// follow with certainty (`;` `|` `$()` backticks, redirects, a backslash, a brace, a `cd` it can't resolve) is "can't
/// measure", never a guess. The scripts only read: find, du, git diff / rev-list / log / clean -n, with
/// `--no-optional-locks` so git writes no index, and no fsmonitor, signature check or lazy fetch. A repository with a
/// `filter.*` config (git would run its clean filter on diff) is not measured.
class BlastStep {
  const BlastStep(this.title, this.noun, this.command, {this.group = false});

  /// The listing is a tree of paths (rm): its lines are summarised by folder. Else they are a list (git's), kept in its order.
  final bool group;

  /// "rm · build", "git reset --hard".
  final String title;

  /// What the count counts: "files", "commits".
  final String noun;

  /// The whole shell line to run on the host: a fixed script and quoted arguments.
  final String command;
}

/// The plan for one request: [steps] to measure, or [cant], why it can't be (and so nothing runs).
class BlastPlan {
  const BlastPlan.steps(this.steps) : cant = null;
  const BlastPlan.cant(String this.cant) : steps = const [];
  final List<BlastStep> steps;
  final String? cant;
}

/// One line of the list: a file or a git line, or a folder with the [inside] entries that go with it (`build/  1,204 files`).
class BlastEntry {
  const BlastEntry(this.path, [this.inside = 0, this.partial = false, String? name]) : name = name ?? path;
  final String path;

  /// What the list shows: relative to the rm target (`node_modules`), so every row starts at the same place.
  final String name;
  final int inside;

  /// The listing stopped inside this folder (the cap), so [inside] is at least that.
  final bool partial;
}

/// What one measured step shows.
class BlastLines {
  const BlastLines(this.title, this.summary, this.entries, this.more, {this.capped = false, this.noun = 'files'});

  /// What the lines are: files, or commits.
  final String noun;
  final String title;
  final String summary;

  /// What would go, folders summarised, the biggest first (a git list keeps git's order).
  final List<BlastEntry> entries;

  /// Listing entries the host did not send (it stops at 10000).
  final int more;

  /// The host stopped at its cap: [more] is a floor, and the last folder's count is too.
  final bool capped;

  /// The paths of [entries].
  List<String> get files => [for (final e in entries) e.path];
}

/// The entries shown under the summary; the rest are behind "+ N more".
const blastRows = 5;

// ---- the fixed scripts (never built from the command text) ----
//
// Output framing: every listing line is printed with a leading `=`, and the only other lines are our own `#...` markers, so
// no file name (a name with a newline is turned into `?`) can pass for a marker. Counts and listings stop at 10001 entries
// (`#capped`), so a huge tree ends the traversal instead of running on; a line is cut at 1024 characters.

/// $1 = how many folder steps follow, then that many (L or P, path) pairs: the agent's folder, then each `cd` of the command
/// (L: as the shell's cd) and each `git -C` (P: as git's chdir). The kernel resolves `..` and symlinks on the host exactly
/// as the real command will; nothing is joined or normalised here.
const _chain = r'''
c=$1; shift
while [ "$c" -gt 0 ]; do
  if [ "$1" = P ]; then cd -P -- "$2" 2>/dev/null || { echo '#gone'; exit; }
  else cd -- "$2" 2>/dev/null || { echo '#gone'; exit; }; fi
  shift 2; c=$((c-1))
done
''';

const _gitPrelude = r'''
export GIT_NO_LAZY_FETCH=1
G='git --no-optional-locks -c core.fsmonitor=false -c log.showSignature=false'
$G rev-parse --git-dir >/dev/null 2>&1 || { echo '#norepo'; exit; }
# Only the repository's own config (and its includes): the user's global and system config, git-lfs's filter.lfs.* among it, is theirs.
{ $G config --local --includes --get-regexp '^filter\.' || $G config --worktree --includes --get-regexp '^filter\.'; } >/dev/null 2>&1 && { echo '#unsafe'; exit; }
''';

const _cap = r'''| head -n 10001 | awk 'NR<=10000{print "=" substr($0,1,1024)} END{print "#count " NR; if (NR>10000) print "#capped"}' ''';

/// The listing cap as a shell fragment, for its test.
@visibleForTesting
const blastCap = _cap;

String _script(String raw) => '$_chain${raw.replaceAll('@PRE@', _gitPrelude)}'.replaceAll('@CAP@', _cap);

/// Then $1 recursive (1/0), $2 path as written, or its folder when $3 is a name pattern, $4 (1/0) the path ended in a slash, so a symlink
/// there is followed (as rm does); a pattern's folder is always followed.
final _rmScript = _script(r'''
r=$1; d=$2; n=$3
if [ -n "$n" ]; then h=-H; i=; elif [ "$4" = 1 ]; then h=-H; i=-H; else h=; i=; fi
E() {
  if [ -z "$n" ]; then find $h "$d" -maxdepth 0 "$@"
  else
    case $n in
      .*) find $h "$d" -mindepth 1 -maxdepth 1 -name "$n" "$@" ;;
      *) find $h "$d" -mindepth 1 -maxdepth 1 -name "$n" ! -name '.*' "$@" ;;
    esac
  fi
}
if [ "$r" = 1 ]; then
  P() { E -exec find $i {} -print0 \; ; }
  Q() { E -exec du -sk $i {} + ; }
else
  P() { E ! -type d -print0 ; }
  Q() { E ! -type d -exec du -k {} + ; }
fi
R=$(P 2>/dev/null | tr '\n' '?' 2>/dev/null | tr '\0' '\n' 2>/dev/null @CAP@)
echo "$R"
printf '%s\n' "$R" | grep -qx '#capped' || echo "#kb $(Q 2>/dev/null | awk '{s+=$1}END{print s+0}')"
''');

/// Then git diff arguments (a ref, then `--` and pathspecs): files whose changes would be lost.
final _diffScript = _script(r'''
@PRE@
# --ignore-submodules=all: a submodule's own filter config would still run, so a change inside one is not listed.
echo "#text $($G diff --shortstat --ignore-submodules=all --no-ext-diff --no-textconv "$@" 2>/dev/null)"
$G diff --name-status --ignore-submodules=all --no-ext-diff --no-textconv "$@" 2>/dev/null @CAP@
''');

/// Then `git clean` flags (-d, -x, -X), `--` and pathspecs.
final _cleanScript = _script(r'''
@PRE@
$G clean -n "$@" 2>/dev/null | sed 's/^Would remove //' @CAP@
''');

/// Then $1 the commits the push sends from (HEAD or a branch), $3 the remote-tracking ref it overwrites.
final _pushScript = _script(r'''
@PRE@
$G rev-parse --verify --quiet "$2^{commit}" >/dev/null && $G rev-parse --verify --quiet "$1^{commit}" >/dev/null || { echo '#noref'; exit; }
echo "#count $($G rev-list --count "$1..$2" 2>/dev/null)"
$G log --oneline -n 200 "$1..$2" -- 2>/dev/null | sed 's/^/=/'
''');

String _run(String script, List<String> args, List<String> chain) => "sh -c ${shQuote(script)} sh ${[chain.length ~/ 2, ...chain, ...args].join(' ')}";

// ---- the parser ----

class _Word {
  _Word(this.text, this.pattern, this.glob, this.tilde);

  /// What the shell would see after removing quotes.
  final String text;

  /// [text] as a `find -name` pattern: quoted `*?[` escaped.
  final String pattern;

  /// An unquoted `*`, `?` or `[`.
  final bool glob;

  /// Starts with an unquoted `~`.
  final bool tilde;
}

/// The words of each `&&`-separated segment of [s]; null when it uses any other shell syntax.
List<List<_Word>>? _split(String s) {
  final segs = <List<_Word>>[[]];
  var text = StringBuffer(), pat = StringBuffer();
  var inWord = false, glob = false, tilde = false;
  void end() {
    if (inWord) segs.last.add(_Word(text.toString(), pat.toString(), glob, tilde));
    text = StringBuffer();
    pat = StringBuffer();
    inWord = glob = tilde = false;
  }

  void add(String c, {bool quoted = false}) {
    if (!inWord && c == '~' && !quoted) tilde = true;
    inWord = true;
    text.write(c);
    final meta = '*?[\\'.contains(c);
    if (meta && !quoted && c != '\\') glob = true;
    pat.write(meta && quoted ? '\\$c' : c);
  }

  for (var i = 0; i < s.length; i++) {
    final c = s[i];
    if (c == "'") {
      inWord = true;
      final j = s.indexOf("'", i + 1);
      if (j < 0) return null;
      for (final q in s.substring(i + 1, j).split('')) {
        add(q, quoted: true);
      }
      i = j;
    } else if (c == '"') {
      inWord = true;
      final j = s.indexOf('"', i + 1);
      if (j < 0) return null;
      for (final q in s.substring(i + 1, j).split('')) {
        if (q == r'$' || q == '`' || q == '\\' || q == '!') return null;
        add(q, quoted: true);
      }
      i = j;
    } else if (c == ' ' || c == '\t') {
      end();
    } else if (c == '&' && i + 1 < s.length && s[i + 1] == '&') {
      end();
      segs.add([]);
      i++;
    } else if (r'$`\;|&<>(){}!#'.contains(c) || c == '\n' || c == '\r') {
      return null;
    } else {
      add(c);
    }
  }
  end();
  return segs;
}

/// Where the command runs, as steps for [_chain]; [known] false when the agent's current folder isn't known here.
class _Here {
  const _Here(this.chain, this.known);
  const _Here.unknown() : this(const [], false);
  final List<String> chain;
  final bool known;
}

const _unknownHere = 'The agent\'s current folder isn\'t known here.';

bool _absolute(_Word w) => w.text.startsWith('/') || (w.tilde && (w.text == '~' || w.text.startsWith('~/')));

/// [t] (a path from [w]) as one host-shell word: `~` as "$HOME", a quoted leading `~` or a leading `-` made literal.
String _pathArg(_Word w, String t) {
  final x = !w.tilde && t.startsWith('~') ? './$t' : t;
  return shellDir(x.startsWith('-') ? './$x' : x);
}

final _refName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._/~^@{}-]*$');
final _plainName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._/-]*$');

// A risky word anywhere, for a command whose syntax we can't follow: say so rather than show nothing.
final _riskyLooking = RegExp(r'(^|[\s;&|(/])rm\s+-\S*[rRf]|\bgit\b.*\b(reset|checkout|restore|clean|push)\b');

/// Commands that run another command: a risky one behind them is not parsed, so it is "can't measure", not silence.
const _wrappers = {'sudo', 'doas', 'command', 'env', 'exec', 'nohup', 'time', 'nice', 'xargs', 'builtin', 'sh', 'bash', 'zsh', 'eval'};

/// The plan for [command] run in [cwd] on the agent's host, or null when it isn't a risky command (no section at all).
BlastPlan? blastPlan(String command, {required String? cwd}) {
  final segs = _split(command);
  if (segs == null) return _riskyLooking.hasMatch(command) ? const BlastPlan.cant('It chains or substitutes in a way this can\'t follow safely.') : null;
  final steps = <BlastStep>[];
  String? why;
  var here = cwd != null && (cwd.startsWith('/') || cwd == '~' || cwd.startsWith('~/')) ? _Here(['L', shellDir(cwd)], true) : const _Here.unknown();
  for (final seg in segs) {
    if (seg.isEmpty) continue;
    final words = [for (final w in seg) w.text];
    final env = RegExp(r'^[A-Za-z_]\w*=').hasMatch(words.first);
    final at = words.indexWhere((w) => !RegExp(r'^[A-Za-z_]\w*=').hasMatch(w));
    if (at < 0) continue;
    final name = words[at].split('/').last; // /bin/rm and /usr/bin/git are rm and git
    final args = seg.sublist(at + 1);
    if (name == 'cd' || name == 'pushd') {
      final a = args.length == 1 && !args.first.glob && !args.first.text.startsWith('-') ? args.first : null;
      if (a == null || (a.tilde && !_absolute(a))) {
        here = const _Here.unknown();
      } else if (_absolute(a)) {
        here = _Here(['L', _pathArg(a, a.text)], true);
      } else if (here.known) {
        here = _Here([...here.chain, 'L', _pathArg(a, a.text)], true);
      }
      continue;
    }
    if (_wrappers.contains(name) && _riskyLooking.hasMatch(words.skip(at).join(' '))) {
      why ??= 'It runs the risky command through $name, which this can\'t follow.';
      continue;
    }
    final BlastPlan? p = switch (name) {
      'rm' => _rm(args, here),
      'git' => _git(args, here),
      _ => null,
    };
    if (p == null) continue;
    if (env) {
      why ??= 'It sets environment variables for the command.';
    } else if (p.cant != null) {
      why ??= p.cant;
    } else {
      steps.addAll(p.steps);
    }
  }
  if (why != null) return BlastPlan.cant(why);
  return steps.isEmpty ? null : BlastPlan.steps(steps);
}

BlastPlan? _rm(List<_Word> args, _Here here) {
  var recursive = false, force = false, flags = true;
  final targets = <_Word>[];
  for (final a in args) {
    final t = a.text;
    if (flags && t == '--') {
      flags = false;
    } else if (flags && t.startsWith('--')) {
      if (t == '--recursive') {
        recursive = true;
      } else if (t == '--force') {
        force = true;
      } else if (!const ['--verbose', '--interactive', '--dir', '--one-file-system', '--no-preserve-root'].contains(t)) {
        return const BlastPlan.cant('It uses an rm option this doesn\'t know.');
      }
    } else if (flags && t.startsWith('-') && t.length > 1) {
      for (final c in t.substring(1).split('')) {
        if (c == 'r' || c == 'R') {
          recursive = true;
        } else if (c == 'f') {
          force = true;
        } else if (!'vidI'.contains(c)) {
          return const BlastPlan.cant('It uses an rm option this doesn\'t know.');
        }
      }
    } else {
      targets.add(a);
    }
  }
  if (!recursive && !force || targets.isEmpty) return null;
  final steps = <BlastStep>[];
  for (final w in targets) {
    final t = w.text;
    if (w.tilde && t != '~' && !t.startsWith('~/')) return const BlastPlan.cant('It names another user\'s home.');
    final abs = _absolute(w);
    if (!abs && !here.known) return const BlastPlan.cant(_unknownHere);
    var path = t, name = '';
    // A trailing slash makes rm follow a symlink there: so does the measuring (find -H).
    final slash = !w.glob && t.length > 1 && t.endsWith('/');
    if (w.glob) {
      final j = t.lastIndexOf('/');
      path = j < 0 ? '.' : (j == 0 ? '/' : t.substring(0, j));
      if (RegExp(r'[*?\[]').hasMatch(path)) return const BlastPlan.cant('A wildcard in a folder name can\'t be listed safely.');
      name = w.pattern.substring(w.pattern.lastIndexOf('/') + 1);
    } else if (slash) {
      path = t.substring(0, t.length - 1);
    }
    steps.add(BlastStep('rm · $t', 'files', _run(_rmScript, [recursive ? '1' : '0', _pathArg(w, path), shQuote(name), slash ? '1' : '0'], abs ? const [] : here.chain), group: true));
  }
  return BlastPlan.steps(steps);
}

BlastPlan? _git(List<_Word> args, _Here here) {
  final words = [for (final a in args) a.text];
  var i = 0;
  var cant = false;
  while (i < words.length && words[i].startsWith('-')) {
    final w = words[i];
    if (w == '-C' && i + 1 < words.length) {
      final a = args[i + 1];
      if (a.glob || (a.tilde && !_absolute(a))) {
        here = const _Here.unknown();
      } else if (_absolute(a)) {
        here = _Here(['P', _pathArg(a, a.text)], true);
      } else if (here.known) {
        here = _Here([...here.chain, 'P', _pathArg(a, a.text)], true);
      }
      i += 2;
    } else if (w == '--no-pager' || w == '-P' || w == '--no-optional-locks') {
      i++;
    } else {
      // -c, --git-dir, --work-tree …: they change what git does.
      cant = true;
      i += w == '-c' || w == '--git-dir' || w == '--work-tree' || w == '--namespace' ? 2 : 1;
    }
  }
  if (i >= words.length) return null;
  final sub = words[i];
  final rest = words.sublist(i + 1);
  final opts = [for (final w in rest) if (w.startsWith('-')) w];
  final pos = [for (final w in rest) if (w != '--' && !w.startsWith('-')) w];
  bool short(String c) => rest.any((w) => w.startsWith('-') && !w.startsWith('--') && w.contains(c));
  bool has(String long, [String? c]) => rest.contains(long) || (c != null && short(c));

  BlastPlan fail(String why) => BlastPlan.cant(why);
  BlastPlan? done(bool risky, BlastPlan Function() plan) => !risky ? null : cant ? fail('It changes git\'s own settings or paths (-c, --git-dir).') : !here.known ? fail(_unknownHere) : plan();

  switch (sub) {
    case 'reset':
      return done(rest.contains('--hard'), () {
        final refs = [for (final w in pos) w];
        if (refs.length > 1 || refs.any((r) => !_refName.hasMatch(r)) || opts.any((o) => o != '--hard' && o != '-q' && o != '--quiet')) {
          return fail('It resets to something this can\'t read safely.');
        }
        return BlastPlan.steps([BlastStep('git reset --hard', 'files changed', _run(_diffScript, [shQuote(refs.isEmpty ? 'HEAD' : refs.first), '--'], here.chain))]);
      });
    case 'switch':
      return done(has('--force', 'f') || rest.contains('--discard-changes'), () => fail('It forces a switch this can\'t read safely.'));
    case 'checkout' || 'restore':
      final forced = sub == 'checkout' && has('--force', 'f');
      final tree = forced || (sub == 'checkout' ? rest.contains('--') || (pos.length == 1 && pos.first == '.' && rest.length == 1) : !has('--staged', 'S') || has('--worktree', 'W'));
      return done(tree, () {
        if (forced) return fail('It forces a checkout this can\'t read safely.');
        final specs = sub == 'checkout' ? rest.sublist(rest.contains('--') ? rest.indexOf('--') + 1 : 0) : pos;
        if (sub == 'restore' && opts.any((o) => !const ['--worktree', '-W', '--staged', '-S', '--quiet', '-q'].contains(o))) return fail('It restores from somewhere this can\'t read safely.');
        if (sub == 'checkout' && rest.indexOf('--') > 0) return fail('It checks out from a branch this can\'t read safely.');
        return BlastPlan.steps([BlastStep('git $sub', 'files changed', _run(_diffScript, ['--', ...specs.map(shQuote)], here.chain))]);
      });
    case 'clean':
      return done(!has('--dry-run', 'n'), () {
        final flags = <String>[
          if (short('d')) '-d',
          if (short('x')) '-x',
          if (short('X')) '-X',
        ];
        final known = opts.every((o) => RegExp(r'^-[dxXfq]+$').hasMatch(o) || o == '--force' || o == '--quiet');
        if (!known) return fail('It uses a git clean option this can\'t read safely.');
        return BlastPlan.steps([BlastStep('git clean', 'to remove', _run(_cleanScript, [...flags, '--', ...pos.map(shQuote)], here.chain))]);
      });
    case 'push':
      final plus = pos.skip(1).any((w) => w.startsWith('+'));
      final force = rest.any((w) => w == '--force' || w == '--force-if-includes' || w.startsWith('--force-with-lease') || (w.startsWith('-') && !w.startsWith('--') && w.contains('f')));
      final destructive = rest.contains('--mirror') || rest.contains('--delete') || short('d') || pos.skip(1).any((w) => w.startsWith(':'));
      return done(force || plus || destructive, () {
        const ok = ['-u', '--set-upstream', '--no-verify', '-v', '--verbose', '-q', '--quiet', '--follow-tags'];
        if (opts.any((o) => !ok.contains(o) && !o.startsWith('--force') && !RegExp(r'^-[fuvq]+$').hasMatch(o))) return fail('It pushes with an option this can\'t read safely.');
        if (pos.isEmpty) return BlastPlan.steps([BlastStep('git push --force', 'commits', _run(_pushScript, [shQuote('HEAD'), shQuote('@{push}')], here.chain))]);
        final remote = pos.first;
        if (pos.length == 1 || !_plainName.hasMatch(remote)) return fail('It pushes to a remote or branch this can\'t read safely.');
        final steps = <BlastStep>[];
        for (final spec in pos.skip(1)) {
          final s = spec.startsWith('+') ? spec.substring(1) : spec;
          final c = s.indexOf(':');
          final src = c < 0 ? s : s.substring(0, c);
          final dst = (c < 0 ? s : s.substring(c + 1)).replaceFirst('refs/heads/', '');
          if (src.isEmpty || dst.isEmpty || !_plainName.hasMatch(dst) || !(_plainName.hasMatch(src) || src == 'HEAD') || dst.contains('..') || src.contains('..')) {
            return fail('It pushes a branch this can\'t read safely.');
          }
          steps.add(BlastStep('git push --force · $dst', 'commits', _run(_pushScript, [shQuote(src), shQuote('refs/remotes/$remote/$dst')], here.chain)));
        }
        return BlastPlan.steps(steps);
      });
  }
  return null;
}

// ---- measuring ----

/// Runs [plan] on [host] (read-only scripts only) and reads what they print. Throws on a failed connection or a timeout.
Future<List<BlastLines>> measureBlast(Host host, BlastPlan plan, {Duration timeout = const Duration(seconds: 15)}) async {
  final out = await SshExec.use(host, (ssh) async => [for (final s in plan.steps) await ssh.runLogin(s.command)]).timeout(timeout);
  return [for (var i = 0; i < out.length; i++) _read(plan.steps[i], out[i])];
}

String _size(int kb) => kb < 1024 ? '$kb KB' : kb < 1024 * 1024 ? '${(kb / 1024).toStringAsFixed(1)} MB' : '${(kb / 1024 / 1024).toStringAsFixed(1)} GB';

BlastLines _read(BlastStep s, String out) {
  var count = 0, kb = -1;
  var capped = false;
  String? text, said;
  final files = <String>[];
  for (final line in out.split('\n')) {
    // A listing line starts with `=`; anything else is a marker of ours.
    if (line.startsWith('=')) {
      // A glob is found from `.`: its matches print as `./build`, which no one writes.
      files.add(s.group && line.startsWith('=./') ? line.substring(3) : line.substring(1));
    } else if (line == '#gone') {
      said = 'That folder isn\'t there.';
    } else if (line == '#norepo') {
      said = 'It isn\'t a git repository.';
    } else if (line == '#unsafe') {
      said = 'Can\'t measure: the repository has a content filter (filter.*) that git would run.';
    } else if (line == '#noref') {
      said = 'No fetched copy of the remote branch, so there is nothing to compare. (It never fetches.)';
    } else if (line == '#capped') {
      capped = true;
    } else if (line.startsWith('#count ')) {
      count = int.tryParse(line.substring(7).trim()) ?? 0;
    } else if (line.startsWith('#kb ')) {
      kb = int.tryParse(line.substring(4).trim()) ?? -1;
    } else if (line.startsWith('#text ')) {
      text = line.substring(6).trim();
    }
  }
  if (said != null) return BlastLines(s.title, said, const [], 0);
  if (capped) count = 10000;
  // A tree's folders are not counted: the count is its files, as the lines say.
  if (s.group && !capped && count > 0) count = _leaves(files).where((x) => x).length;
  final summary = count == 0
      ? 'Nothing ${s.noun == 'commits' ? 'to drop' : 'there'}.'
      : [
          // git's shortstat already says "3 files changed".
          if (text != null && text.isNotEmpty) text else '$count${capped ? '+' : ''} ${count == 1 ? s.noun.replaceFirst(RegExp(r's\b'), '') : s.noun}',
          if (kb >= 0) _size(kb),
        ].join(' · ');
  // Capped: the host listed 10000 and stopped, so more exists that was not listed.
  return BlastLines(s.title, summary, s.group ? _byFolder(files, capped: capped) : [for (final f in files) BlastEntry(f)],
      capped ? 1 : (count > files.length ? count - files.length : 0),
      capped: capped,
      noun: s.noun);
}

/// Which of [paths] (what `find` printed, depth first) are files: a folder is followed by what is inside it. An empty folder counts
/// as one.
List<bool> _leaves(List<String> paths) => [
      for (var i = 0; i < paths.length; i++)
        i + 1 >= paths.length || !paths[i + 1].startsWith(paths[i].endsWith('/') ? paths[i] : '${paths[i]}/'),
    ];

/// [paths] (what `find` printed, in tree order) as entries: one tree, its children (a folder with its count of entries inside, a
/// file by itself); several trees (a glob), the trees themselves. The most entries first, then by name.
List<BlastEntry> _byFolder(List<String> paths, {bool capped = false}) {
  if (paths.isEmpty) return const [];
  String under(String r) => r.endsWith('/') ? r : '$r/';
  // The trees: a path no earlier one is the folder of.
  final roots = <String>[];
  for (final p in paths) {
    if (roots.isEmpty || !p.startsWith(under(roots.last))) roots.add(p);
  }
  final isRoot = roots.toSet();
  final leaf = _leaves(paths);
  final inside = <String, int>{};
  final names = <String>[];
  String? last; // the entry the last path belongs to: where a capped listing stopped
  if (roots.length == 1) {
    final r = under(roots.single);
    for (var i = 0; i < paths.length; i++) {
      final p = paths[i];
      if (!p.startsWith(r) || p.length == r.length) continue;
      final rel = p.substring(r.length);
      final slash = rel.indexOf('/');
      final child = '$r${slash < 0 ? rel : rel.substring(0, slash)}';
      if (!inside.containsKey(child)) names.add(child);
      inside[child] = (inside[child] ?? 0) + (slash >= 0 && leaf[i] ? 1 : 0);
      last = child;
    }
    if (names.isEmpty) return [BlastEntry(roots.single)]; // a file, or an empty folder, as the command wrote it
  } else {
    var root = '';
    for (var i = 0; i < paths.length; i++) {
      final p = paths[i];
      if (isRoot.contains(p)) {
        root = p;
        names.add(p);
        inside[p] = 0;
      } else if (leaf[i]) {
        inside[root] = (inside[root] ?? 0) + 1;
      }
    }
    last = root;
  }
  // Named from the target: under the one tree, the part after it; for a glob's matches, their own name.
  final from = roots.length == 1 ? under(roots.single).length : 0;
  String named(String n) => roots.length == 1 ? n.substring(from) : n.substring(n.lastIndexOf('/') + 1);
  final e = [for (final n in names) BlastEntry(n, inside[n] ?? 0, capped && n == last && (inside[n] ?? 0) > 0, named(n))];
  e.sort((a, b) => b.inside != a.inside ? b.inside.compareTo(a.inside) : a.path.compareTo(b.path));
  return e;
}
