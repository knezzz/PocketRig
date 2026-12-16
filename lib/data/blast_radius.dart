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
  const BlastStep(this.title, this.noun, this.command, {this.base});

  /// The folder the command runs in: a listed path under it is shown relative to it, as the command names it.
  final String? base;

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

/// What one measured step shows.
class BlastLines {
  const BlastLines(this.title, this.summary, this.files, this.more);
  final String title;
  final String summary;
  final List<String> files;

  /// Listing entries beyond [files].
  final int more;
}

const _listCap = 10;

// ---- the fixed scripts (never built from the command text) ----
//
// Output framing: every listing line is printed with a leading `=`, and the only other lines are our own `#...` markers, so
// no file name (a name with a newline is turned into `?`) can pass for a marker. Counts and listings stop at 10001 entries
// (`#capped`), so a huge tree ends the traversal instead of running on.

const _gitPrelude = r'''
export GIT_NO_LAZY_FETCH=1
G='git --no-optional-locks -c core.fsmonitor=false -c log.showSignature=false'
cd "$1" 2>/dev/null || { echo '#gone'; exit; }
shift
$G rev-parse --git-dir >/dev/null 2>&1 || { echo '#norepo'; exit; }
$G config --get-regexp '^filter\.' >/dev/null 2>&1 && { echo '#unsafe'; exit; }
''';

const _cap = r'''| head -n 10001 | awk 'NR<=10{print "=" $0} END{print "#count " NR; if (NR>10000) print "#capped"}' ''';

String _script(String raw) => raw.replaceAll('@PRE@', _gitPrelude).replaceAll('@CAP@', _cap);

/// $1 recursive (1/0), $2 path, or its folder when $3 is a name pattern, $4 (1/0) the path ended in a slash, so a symlink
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

/// $1 folder, then git diff arguments (a ref, then `--` and pathspecs): files whose changes would be lost.
final _diffScript = _script(r'''
@PRE@
# --ignore-submodules=all: a submodule's own filter config would still run, so a change inside one is not listed.
echo "#text $($G diff --shortstat --ignore-submodules=all --no-ext-diff --no-textconv "$@" 2>/dev/null)"
$G diff --name-status --ignore-submodules=all --no-ext-diff --no-textconv "$@" 2>/dev/null @CAP@
''');

/// $1 folder, then `git clean` flags (-d, -x, -X), `--` and pathspecs.
final _cleanScript = _script(r'''
@PRE@
$G clean -n "$@" 2>/dev/null | sed 's/^Would remove //' @CAP@
''');

/// $1 folder, $2 the commits the push sends from (HEAD or a branch), $3 the remote-tracking ref it overwrites.
final _pushScript = _script(r'''
@PRE@
$G rev-parse --verify --quiet "$2^{commit}" >/dev/null && $G rev-parse --verify --quiet "$1^{commit}" >/dev/null || { echo '#noref'; exit; }
echo "#count $($G rev-list --count "$1..$2" 2>/dev/null)"
$G log --oneline -n 10 "$1..$2" -- 2>/dev/null | sed 's/^/=/'
''');

String _run(String script, List<String> args) => "sh -c ${shQuote(script)} sh ${args.join(' ')}";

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

/// [p] resolved against [base] (both absolute or `~`-rooted), or null when it can't be done without the host.
String? _resolve(String? base, String p) {
  final String joined;
  if (p == '~' || p.startsWith('~/') || p.startsWith('/')) {
    joined = p;
  } else if (p.startsWith('~') || base == null) {
    return null;
  } else {
    joined = '$base/$p';
  }
  final root = joined.startsWith('/') ? '/' : '~';
  final parts = <String>[];
  for (final part in joined.split('/').skip(root == '~' ? 1 : 0)) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (parts.isEmpty) return root == '/' ? '/' : null;
      parts.removeLast();
    } else {
      parts.add(part);
    }
  }
  return root == '/' ? '/${parts.join('/')}' : (parts.isEmpty ? '~' : '~/${parts.join('/')}');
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
  String? dir = cwd == null ? null : _resolve(null, cwd);
  var moved = false; // a cd happened: the folder may now be reached through a symlink
  for (final seg in segs) {
    if (seg.isEmpty) continue;
    final words = [for (final w in seg) w.text];
    final env = RegExp(r'^[A-Za-z_]\w*=').hasMatch(words.first);
    final at = words.indexWhere((w) => !RegExp(r'^[A-Za-z_]\w*=').hasMatch(w));
    if (at < 0) continue;
    final name = words[at].split('/').last; // /bin/rm and /usr/bin/git are rm and git
    final args = seg.sublist(at + 1);
    if (name == 'cd' || name == 'pushd') {
      dir = args.length == 1 && !args.first.glob && args.first.text != '-' ? _resolve(dir, _lit(args.first, args.first.text)) : null;
      moved = true;
      continue;
    }
    if (_wrappers.contains(name) && _riskyLooking.hasMatch(words.skip(at).join(' '))) {
      why ??= 'It runs the risky command through $name, which this can\'t follow.';
      continue;
    }
    final BlastPlan? p = switch (name) {
      'rm' => _rm(args, dir, moved),
      'git' => _git(args, dir, moved),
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

/// [t] (a path from [w]) with a quoted leading `~` made literal, as the shell would.
String _lit(_Word w, String t) => !w.tilde && t.startsWith('~') ? './$t' : t;

/// A `..` the shell resolves on disk (rm, git -C), not as text: one after a folder part (`link/../x`), or any after a `cd`
/// (the folder may be a symlink). A leading `../x` from the agent's own folder is fine.
bool _diskDots(String path, bool moved) {
  var seenFolder = moved;
  for (final part in path.split('/')) {
    if (part == '..') {
      if (seenFolder) return true;
    } else if (part.isNotEmpty && part != '.' && part != '~') {
      seenFolder = true;
    }
  }
  return false;
}

BlastPlan? _rm(List<_Word> args, String? dir, bool moved) {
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
    if (w.tilde && w.text.startsWith('~') && w.text != '~' && !w.text.startsWith('~/')) return const BlastPlan.cant('It names another user\'s home.');
    if (_diskDots(w.text, moved)) return const BlastPlan.cant('A .. after a folder may go through a symlink, so it can\'t be resolved without the host.');
    String? folder, name;
    if (w.glob) {
      final j = w.text.lastIndexOf('/');
      final head = j < 0 ? '.' : w.text.substring(0, j == 0 ? 1 : j);
      if (RegExp(r'[*?\[]').hasMatch(head)) return const BlastPlan.cant('A wildcard in a folder name can\'t be listed safely.');
      folder = _resolve(dir, _lit(w, head));
      name = w.pattern.substring(w.pattern.lastIndexOf('/') + 1);
    } else {
      folder = _resolve(dir, _lit(w, w.text));
    }
    if (folder == null) return const BlastPlan.cant('It names a folder this can\'t resolve without running the command.');
    // A trailing slash makes rm follow a symlink there: so does the measuring.
    final slash = !w.glob && w.text.length > 1 && w.text.endsWith('/');
    steps.add(BlastStep('rm · ${w.text}', 'files', _run(_rmScript, [recursive ? '1' : '0', shellDir(folder), shQuote(name ?? ''), slash ? '1' : '0']), base: dir));
  }
  return BlastPlan.steps(steps);
}

BlastPlan? _git(List<_Word> args, String? dir, bool moved) {
  final words = [for (final a in args) a.text];
  var i = 0;
  var cant = false, dots = false;
  while (i < words.length && words[i].startsWith('-')) {
    final w = words[i];
    if (w == '-C' && i + 1 < words.length) {
      if (_diskDots(words[i + 1], moved)) dots = true;
      dir = _resolve(dir, words[i + 1]);
      moved = true;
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
  BlastPlan? done(bool risky, BlastPlan Function() plan) => !risky ? null : cant ? fail('It changes git\'s own settings or paths (-c, --git-dir).') : dots ? fail('A .. after a folder may go through a symlink, so it can\'t be resolved without the host.') : dir == null ? fail('It runs in a folder this can\'t resolve.') : plan();
  final d = dir == null ? '' : shellDir(dir);

  switch (sub) {
    case 'reset':
      return done(rest.contains('--hard'), () {
        final refs = [for (final w in pos) w];
        if (refs.length > 1 || refs.any((r) => !_refName.hasMatch(r)) || opts.any((o) => o != '--hard' && o != '-q' && o != '--quiet')) {
          return fail('It resets to something this can\'t read safely.');
        }
        return BlastPlan.steps([BlastStep('git reset --hard', 'files changed', _run(_diffScript, [d, shQuote(refs.isEmpty ? 'HEAD' : refs.first), '--']))]);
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
        return BlastPlan.steps([BlastStep('git $sub', 'files changed', _run(_diffScript, [d, '--', ...specs.map(shQuote)]))]);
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
        return BlastPlan.steps([BlastStep('git clean', 'to remove', _run(_cleanScript, [d, ...flags, '--', ...pos.map(shQuote)]))]);
      });
    case 'push':
      final plus = pos.skip(1).any((w) => w.startsWith('+'));
      final force = rest.any((w) => w == '--force' || w == '--force-if-includes' || w.startsWith('--force-with-lease') || (w.startsWith('-') && !w.startsWith('--') && w.contains('f')));
      final destructive = rest.contains('--mirror') || rest.contains('--delete') || short('d') || pos.skip(1).any((w) => w.startsWith(':'));
      return done(force || plus || destructive, () {
        const ok = ['-u', '--set-upstream', '--no-verify', '-v', '--verbose', '-q', '--quiet', '--follow-tags'];
        if (opts.any((o) => !ok.contains(o) && !o.startsWith('--force') && !RegExp(r'^-[fuvq]+$').hasMatch(o))) return fail('It pushes with an option this can\'t read safely.');
        if (pos.isEmpty) return BlastPlan.steps([BlastStep('git push --force', 'commits', _run(_pushScript, [d, shQuote('HEAD'), shQuote('@{push}')]))]);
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
          steps.add(BlastStep('git push --force · $dst', 'commits', _run(_pushScript, [d, shQuote(src), shQuote('refs/remotes/$remote/$dst')])));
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
      final f = line.substring(1);
      final b = s.base;
      if (files.length < _listCap) files.add(b != null && f.startsWith('${b == '/' ? '' : b}/') ? f.substring((b == '/' ? 0 : b.length) + 1) : f);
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
  final summary = count == 0
      ? 'Nothing ${s.noun == 'commits' ? 'to drop' : 'there'}.'
      : [
          // git's shortstat already says "3 files changed".
          if (text != null && text.isNotEmpty) text else '$count${capped ? '+' : ''} ${s.noun}',
          if (kb >= 0) _size(kb),
        ].join(' · ');
  return BlastLines(s.title, summary, files, count > files.length ? count - files.length : 0);
}
