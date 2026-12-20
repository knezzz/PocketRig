import 'dart:async' show scheduleMicrotask;
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../models.dart';
import '../ssh/ssh_exec.dart';
import 'projects.dart' show shQuote;

/// Where a project keeps its app icon, in the order they are tried: `folders|file patterns`. A folder is a fixed path (a `*`
/// stands for one folder name, so the search is never deeper than the pattern); the first line with an image wins.
const _specs = '''ios/*/Assets.xcassets/AppIcon.appiconset|*.png
macos/*/Assets.xcassets/AppIcon.appiconset|*.png
*/Assets.xcassets/AppIcon.appiconset|*.png
android/app/src/main/res/mipmap-*|ic_launcher.png ic_launcher.webp
app/src/main/res/mipmap-*|ic_launcher.png ic_launcher.webp
web/icons|*.png
web|favicon.png apple-touch-icon*.png
public static src/assets|favicon*.png apple-touch-icon*.png logo*.png
assets|icon*.png app_icon*.png logo*.png
assets/icons assets/images|icon*.png app_icon*.png logo*.png
.|icon.png logo.png icon.jpg logo.jpg''';

/// The most bytes one search run sends back (a project that doesn't fit is looked up by the next run).
const iconRunBudget = 4 * 1024 * 1024;

/// One file's cap: nothing bigger is read.
const iconFileCap = 1024 * 1024;

const _mark = '@@icon';

/// The one read-only shell command that looks for each of [paths]' icon on a host and prints, per project, `@@icon<TAB>path`
/// then the image as one line of base64, or `@@none<TAB>path` when there is none. It stays inside the folder (a folder or file
/// that is a symlink, or whose real path leaves the project, is skipped), looks only at the fixed places above, reads files up
/// to [iconFileCap], and picks the smallest square PNG that is at least 256 px (else the largest smaller one).
String projectIconScript(List<String> paths, {int budget = iconRunBudget}) => '''
specs=${shQuote(_specs)}
budget=$budget; used=0
dimof() { od -An -tu1 -N24 "\$1" | tr '\\n' ' ' | awk '\$1==137 && \$2==80 && \$3==78 && \$4==71 { print \$17*16777216+\$18*65536+\$19*256+\$20, \$21*16777216+\$22*65536+\$23*256+\$24; next } { print 0, 0 }'; }
pickin() {
  printf '%s\\n' "\$specs" | while IFS='|' read -r dirs pats; do
    out=\$(
      for d in \$dirs; do
        [ -d "\$d" ] && [ ! -L "\$d" ] || continue
        real=\$(cd -P -- "\$d" 2>/dev/null && pwd -P)
        [ "\$real" = "\$r" ] || [ "\${real#"\$r"/}" != "\$real" ] || continue
        set -f
        for pat in \$pats; do
          set +f
          for f in "\$d"/\$pat; do
            [ -f "\$f" ] && [ ! -L "\$f" ] || continue
            s=\$(wc -c < "\$f" | tr -d ' '); [ "\$s" -gt 0 ] && [ "\$s" -le $iconFileCap ] || continue
            echo "\$(dimof "\$f") \$s \$f"
          done
        done
      done | head -60 | awk '
        { w[NR]=\$1; h[NR]=\$2; l[NR]=\$0 }
        END {
          for (i=1;i<=NR;i++) if (w[i]==h[i] && w[i]>0) {
            if (w[i]>=256) { if (!big || w[i]<bw) { big=i; bw=w[i] } } else if (!small || w[i]>sw) { small=i; sw=w[i] }
          }
          if (!big && !small) for (i=1;i<=NR;i++) if (w[i]==0) { small=i; break }
          i = big ? big : small
          if (i) { sub(/^[^ ]+ [^ ]+ [^ ]+ /, "", l[i]); print l[i] }
        }')
    if [ -n "\$out" ]; then printf '%s\\n' "\$out"; break; fi
  done
}
for p in ${paths.map(shQuote).join(' ')}; do
  q=\$p
  case \$p in "~/"*) p="\$HOME/\${p#\\~/}";; esac
  r=\$(cd -P -- "\$p" 2>/dev/null && pwd -P) || continue
  f=\$(cd "\$r" && pickin)
  if [ -z "\$f" ]; then printf '@@none\\t%s\\n' "\$q"; continue; fi
  s=\$(wc -c < "\$r/\$f" | tr -d ' ')
  [ \$((used + s)) -le \$budget ] || continue
  used=\$((used + s))
  printf '$_mark\\t%s\\n' "\$q"
  base64 < "\$r/\$f" | tr -d '\\n'; echo
done
''';

/// What [projectIconScript] printed: each project's image bytes, or null for "no icon".
Map<String, Uint8List?> parseProjectIcons(String out) {
  final res = <String, Uint8List?>{};
  final lines = const LineSplitter().convert(out);
  for (var i = 0; i < lines.length; i++) {
    final l = lines[i];
    if (l.startsWith('@@none\t')) {
      res[l.substring(7)] = null;
    } else if (l.startsWith('$_mark\t') && i + 1 < lines.length) {
      try {
        res[l.substring(_mark.length + 1)] = base64.decode(lines[++i].trim());
      } on FormatException {
        // a cut line: looked up again next time
      }
    }
  }
  return res;
}

/// The icons found in projects' folders, fetched in the background a host at a time. A project shows its letter until its icon
/// arrives, and keeps it for [fresh] (a failed host is asked again after [retry]); nothing is persisted.
class ProjectIcons extends ChangeNotifier {
  static const fresh = Duration(hours: 6);
  static const retry = Duration(minutes: 10);
  static const _batch = 25;

  final _have = <String, (Uint8List?, DateTime)>{};
  final _asked = <String, (Host, String)>{};
  bool _queued = false;

  static String _key(Host h, String path) => '${h.id}\n$path';

  /// The icon bytes for [path] on [host], or null (none, or not looked up yet: then a lookup is queued).
  Uint8List? of(Host host, String path) {
    if (isHomeFolder(path) || path.startsWith('(')) return null;
    final k = _key(host, path);
    final got = _have[k];
    if (got == null || DateTime.now().difference(got.$2) >= fresh) {
      _asked[k] = (host, path);
      // Everything one frame builds is asked together, in one command a host.
      if (!_queued) {
        _queued = true;
        scheduleMicrotask(_run);
      }
    }
    return got?.$1;
  }

  Future<void> _run() async {
    _queued = false;
    final byHost = <String, (Host, List<String>)>{};
    for (final (h, p) in _asked.values) {
      (byHost[h.id] ??= (h, [])).$2.add(p);
    }
    _asked.clear();
    for (final (h, paths) in byHost.values) {
      for (var i = 0; i < paths.length; i += _batch) {
        final part = paths.sublist(i, (i + _batch).clamp(0, paths.length));
        // Marked so the same path is not asked for again while this run is out.
        for (final p in part) {
          _have.putIfAbsent(_key(h, p), () => (null, DateTime.now().subtract(fresh - retry)));
        }
        try {
          // /bin/sh, whatever the person's login shell is: the script is plain sh (zsh would not split or glob its variables).
          final out = await SshExec.use(h, (ssh) => ssh.run('/bin/sh -c ${shQuote(projectIconScript(part))}'));
          for (final e in parseProjectIcons(out).entries) {
            _have[_key(h, e.key)] = (await _squareOrNull(e.value), DateTime.now());
          }
        } catch (_) {
          // unreachable host: the letters stay and it is tried again after [retry]
        }
      }
    }
    notifyListeners();
  }

  /// A picture is used only when it decodes and is square.
  static Future<Uint8List?> _squareOrNull(Uint8List? b) async {
    if (b == null) return null;
    try {
      final codec = await ui.instantiateImageCodec(b);
      final f = await codec.getNextFrame();
      final ok = f.image.width == f.image.height;
      f.image.dispose();
      codec.dispose();
      return ok ? b : null;
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  void clear() => _have.clear();

  @visibleForTesting
  void put(Host host, String path, Uint8List? bytes) {
    _have[_key(host, path)] = (bytes, DateTime.now());
    notifyListeners();
  }
}

final projectIcons = ProjectIcons();
