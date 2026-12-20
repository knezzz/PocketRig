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

/// The largest side, in pixels, of a picture that is decoded: a small file can hold a huge image (a decompression bomb), so a PNG
/// whose header says more is skipped on the host and again here.
const iconMaxSide = 1024;

const _mark = '@@icon';

/// The one read-only shell command that looks for each of [paths]' icon on a host and prints, per project, `@@icon<TAB>path`
/// then the image as one line of base64, or `@@none<TAB>path` when there is none. It stays inside the folder (a folder or file
/// that is a symlink, or whose real path leaves the project, is skipped), looks only at the fixed places above, reads files up
/// to [iconFileCap], and picks the smallest square PNG that is at least 256 px (else the largest smaller one).
String projectIconScript(List<String> paths, {int budget = iconRunBudget}) => '''
specs=${shQuote(_specs)}
budget=$budget; used=0
# A hung folder must not leave this running: it ends itself after 45 s (the app waits 60).
(sleep 45; kill -TERM \$\$) </dev/null >/dev/null 2>&1 &
wd=\$!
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
            # A name with a newline could forge a candidate line below: never considered.
            [ "\$(printf %s "\$f" | wc -l | tr -d ' ')" = 0 ] || continue
            [ -f "\$f" ] && [ ! -L "\$f" ] || continue
            s=\$(wc -c < "\$f" | tr -d ' '); [ "\$s" -gt 0 ] && [ "\$s" -le $iconFileCap ] || continue
            echo "\$(dimof "\$f") \$s \$f"
          done
        done
      done | head -60 | awk '
        \$1 > $iconMaxSide || \$2 > $iconMaxSide { next }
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
  # Checked again right before it is read: a regular file, not a link, inside the project, within the cap.
  [ "\$(printf %s "\$f" | wc -l | tr -d ' ')" = 0 ] && [ -f "\$r/\$f" ] && [ ! -L "\$r/\$f" ] || continue
  fdir=\$(cd -P -- "\$r/\${f%/*}" 2>/dev/null && pwd -P)
  [ "\$fdir" = "\$r" ] || [ "\${fdir#"\$r"/}" != "\$fdir" ] || continue
  s=\$(wc -c < "\$r/\$f" 2>/dev/null | tr -d ' '); s=\${s:-0}
  [ "\$s" -gt 0 ] && [ "\$s" -le $iconFileCap ] && [ \$((used + s)) -le \$budget ] || continue
  used=\$((used + s))
  printf '$_mark\\t%s\\n' "\$q"
  base64 < "\$r/\$f" | tr -d '\\n'; echo
done
kill \$wd 2>/dev/null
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

/// A found icon: its bytes, and where its picture is inside them. Icons often carry a margin (a macOS one is inset about 10%),
/// which would show as a halo in a tile, so the tile draws just the picture: [l], [t] and [side] are its square, as fractions
/// of the image. [plate]: the picture is mostly see-through (a glyph, a logo), so it sits on a neutral fill; a solid icon needs none.
class ProjectIcon {
  const ProjectIcon(this.bytes, {this.l = 0, this.t = 0, this.side = 1, this.plate = false});
  final Uint8List bytes;
  final double l, t, side;
  final bool plate;

  static const _decodeSide = 256;

  /// A PNG's width and height from its header, or null when [b] isn't one.
  static (int, int)? pngSize(Uint8List b) {
    if (b.length < 24 || b[0] != 137 || b[1] != 80 || b[2] != 78 || b[3] != 71) return null;
    final d = ByteData.sublistView(b);
    return (d.getUint32(16), d.getUint32(20));
  }

  /// Reads [b]: null when it isn't a picture the app can draw, or isn't square.
  static Future<ProjectIcon?> read(Uint8List? b) async {
    if (b == null) return null;
    ui.Codec? codec;
    ui.Image? img;
    try {
      // A PNG says its size in its header: a huge one is never decoded. Any picture is decoded at 256 px at most, not full size.
      final head = pngSize(b);
      if (head != null && (head.$1 > iconMaxSide || head.$2 > iconMaxSide)) return null;
      codec = await ui.instantiateImageCodec(b, targetWidth: _decodeSide);
      img = (await codec.getNextFrame()).image;
      final w = img.width, h = img.height;
      if (w != h) return null;
      final data = await img.toByteData();
      if (data == null) return null;
      var minX = w, minY = h, maxX = -1, maxY = -1, solid = 0;
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final a = data.getUint8((y * w + x) * 4 + 3);
          if (a < 16) continue;
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
          if (a >= 200) solid++;
        }
      }
      if (maxX < 0) return null; // nothing visible
      final side = (maxX - minX + 1) > (maxY - minY + 1) ? maxX - minX + 1 : maxY - minY + 1;
      // The square of that size centred on the picture, kept inside the image.
      final cx = (minX + maxX + 1) / 2, cy = (minY + maxY + 1) / 2;
      final l = (cx - side / 2).clamp(0, w - side).toDouble(), t = (cy - side / 2).clamp(0, h - side).toDouble();
      // A glyph keeps its own margin, on the neutral fill: cropped, it would fill the tile edge to edge.
      // Solid art (a macOS icon's rounded square fills about 80% of its image) is mostly opaque and large; anything else is a glyph.
      if (solid < 0.6 * (maxX - minX + 1) * (maxY - minY + 1) || side < 0.75 * w) return ProjectIcon(b, plate: true);
      return ProjectIcon(b, l: l / w, t: t / h, side: side / w);
    } catch (_) {
      return null;
    } finally {
      img?.dispose();
      codec?.dispose();
    }
  }
}

/// The icons found in projects' folders, fetched in the background a host at a time. A project shows its letter until its icon
/// arrives, and keeps it for [fresh] (a failed host is asked again after [retry]); nothing is persisted.
class ProjectIcons extends ChangeNotifier {
  static const fresh = Duration(hours: 6);
  static const retry = Duration(minutes: 10);
  static const _batch = 25;
  static const hostTimeout = Duration(seconds: 60);

  final _have = <String, (ProjectIcon?, DateTime)>{};
  final _asked = <String, (Host, String)>{};
  bool _queued = false;

  static String _key(Host h, String path) => '${h.id}\n$path';

  /// The icon bytes for [path] on [host], or null (none, or not looked up yet: then a lookup is queued).
  ProjectIcon? of(Host host, String path) {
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
    // Hosts in parallel, each with its own time limit and its own notification: a slow one holds back nobody else's icons.
    await Future.wait([for (final (h, paths) in byHost.values) _runHost(h, paths)]);
  }

  /// One host's lookups, [_batch] projects a command.
  Future<void> _runHost(Host h, List<String> paths) async {
    for (var i = 0; i < paths.length; i += _batch) {
      final part = paths.sublist(i, (i + _batch).clamp(0, paths.length));
      // Marked so the same path is not asked for again while this run is out.
      for (final p in part) {
        _have.putIfAbsent(_key(h, p), () => (null, DateTime.now().subtract(fresh - retry)));
      }
      try {
        // /bin/sh, whatever the person's login shell is: the script is plain sh (zsh would not split or glob its variables).
        // The output (megabytes of base64) stays out of the SSH log.
        final out = await SshExec.use(h, (ssh) => ssh.run('/bin/sh -c ${shQuote(projectIconScript(part))}', logOutput: false))
            .timeout(hostTimeout);
        for (final e in parseProjectIcons(out).entries) {
          _have[_key(h, e.key)] = (await ProjectIcon.read(e.value), DateTime.now());
        }
      } catch (_) {
        // unreachable or slow host: the letters stay and it is tried again after [retry]
      }
      notifyListeners();
    }
  }

  @visibleForTesting
  void clear() => _have.clear();

  @visibleForTesting
  void put(Host host, String path, ProjectIcon? icon) {
    _have[_key(host, path)] = (icon, DateTime.now());
    notifyListeners();
  }
}

final projectIcons = ProjectIcons();
