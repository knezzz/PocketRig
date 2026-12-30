import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../api/client_cache.dart';
import '../api/openrig_client.dart';
import '../models.dart';

/// OpenRig's Press posts across computers: `project/press/<YYYY-MM-DD>/posts/<id>[.rN].md` in each daemon's workspace
/// root. The file rules are OpenRig's (studio/server/places/lib/press.mjs); the highest readable revision wins.
class PressPost {
  const PressPost({required this.host, required this.date, required this.slug, required this.title, this.summary, required this.author, required this.at, required this.body});

  /// The computer it is on.
  final Host host;

  /// Its day folder and file id: together what a `/home/<date>/posts/<slug>` link names.
  final String date, slug;
  final String title, author, body;
  final String? summary;

  /// The header's time, else the file's.
  final DateTime at;
}

/// What one computer's Press gave. [none] is a computer with no posts, which is not one that couldn't be read ([failed]).
enum PressState { posts, none, unsupported, failed }

/// The one source of posts. It reads only when a view calls [refresh]: no timer, nothing while no view shows it.
class Press extends ChangeNotifier {
  /// How many of the newest posts are kept; older days are not read.
  static const latest = 30;

  /// Newest first, across the computers of the last [refresh].
  List<PressPost> posts = const [];

  /// By host id.
  Map<String, PressState> states = const {};

  final _byHost = <String, List<PressPost>>{};

  /// Parsed files by host and path, read again only when their time or size changes. A null post is a file that
  /// can't be shown.
  final _files = <String, ({String stamp, PressPost? post})>{};
  Future<void> _running = Future.value();

  Future<void> refresh(List<Host> hosts) => _running = _running.then((_) => _refresh(hosts));

  Future<void> _refresh(List<Host> hosts) async {
    final read = await Future.wait([for (final h in hosts) _host(h)]);
    states = {for (final (i, h) in hosts.indexed) h.id: read[i]};
    _byHost.removeWhere((id, _) => !states.containsKey(id));
    posts = ([for (final l in _byHost.values) ...l]..sort((a, b) => b.at.compareTo(a.at))).take(latest).toList();
    notifyListeners();
  }

  /// A computer that can't be read keeps the posts it gave last.
  Future<PressState> _host(Host host) async {
    try {
      final api = cachedClient(host);
      final root = await api.workspaceFiles('list', 'project/press');
      if (root.status != 200) {
        final state = _why(root);
        if (state != PressState.failed) _byHost.remove(host.id);
        return state;
      }
      final days = [for (final e in _entries(root.json)) if (e['type'] == 'dir' && _day.hasMatch('${e['name']}')) '${e['name']}']
        ..sort((a, b) => b.compareTo(a));
      final found = <PressPost>[];
      for (final day in days) {
        if (found.length >= latest) break;
        found.addAll(await _readDay(api, host, day));
      }
      _byHost[host.id] = found;
      return found.isEmpty ? PressState.none : PressState.posts;
    } catch (_) {
      return PressState.failed;
    }
  }

  /// A missing folder is no posts; a daemon without the route, or with no workspace root, is unsupported.
  static PressState _why(({int status, Object? json}) r) {
    final j = r.json, error = j is Map ? j['error'] : null;
    if (error == 'stat_failed' && '${(j as Map)['message']}'.contains('ENOENT')) return PressState.none;
    if (error == 'root_unknown' || error == 'files_routes_unavailable' || (r.status == 404 && error == null)) return PressState.unsupported;
    return PressState.failed;
  }

  static final _day = RegExp(r'^\d{4}-\d{2}-\d{2}$');
  static final _name = RegExp(r'^([a-z0-9][a-z0-9-]{0,63}?)(?:\.r([2-9]|[1-9]\d{1,3}))?\.md$');
  static const _maxBytes = 1024 * 1024;

  static List<Map> _entries(Object? json) => json is Map && json['entries'] is List ? (json['entries'] as List).whereType<Map>().toList() : const [];

  Future<List<PressPost>> _readDay(OpenRigClient api, Host host, String day) async {
    final dir = 'project/press/$day/posts';
    final listed = await api.workspaceFiles('list', dir);
    if (listed.status != 200) {
      if (_why(listed) == PressState.none) return const []; // a day with journals only
      throw OpenRigException('Could not list $dir');
    }
    // Every revision of each post, newest first.
    final revisions = <String, List<(int, Map)>>{};
    for (final e in _entries(listed.json)) {
      final m = _name.firstMatch('${e['name']}');
      if (e['type'] != 'file' || m == null || (e['size'] is num && e['size'] > _maxBytes)) continue;
      (revisions[m[1]!] ??= []).add((int.parse(m[2] ?? '1'), e));
    }
    Future<PressPost?> newest(String slug, List<(int, Map)> revs) async {
      revs.sort((a, b) => b.$1.compareTo(a.$1));
      for (final (_, e) in revs) {
        final path = '$dir/${e['name']}', key = '${host.id}|$path', stamp = '${e['mtime']}|${e['size']}';
        var had = _files[key];
        if (had == null || had.stamp != stamp) {
          final r = await api.workspaceFiles('read', path);
          final j = r.json;
          if (r.status != 200 || j is! Map) continue; // not remembered: read again next time
          final post = j['truncated'] == true || j['content'] is! String
              ? null
              : parsePost(j['content'] as String, host: host, date: day, slug: slug, modified: DateTime.tryParse('${e['mtime']}'));
          had = _files[key] = (stamp: stamp, post: post);
        }
        if (had.post case final post?) return post;
      }
      return null;
    }

    final slugs = revisions.keys.toList();
    return [
      for (var i = 0; i < slugs.length; i += 6)
        ...(await Future.wait([for (final s in slugs.skip(i).take(6)) newest(s, revisions[s]!)])).nonNulls,
    ];
  }
}

final press = Press();

final _front = RegExp(r'^---[ \t]*\r?\n([\s\S]*?)\r?\n---[ \t]*(?:\r?\n|$)');
final _field = RegExp(r'^([A-Za-z][A-Za-z0-9_]*):(?:[ \t]+(.*?))?[ \t]*$');
final _seat = RegExp(r'^[A-Za-z0-9][\w.-]*@[A-Za-z0-9][\w.-]*$');

/// A post file, or null when it breaks a rule the app depends on. Unlike Studio, a field it doesn't know is passed
/// over, so a newer OpenRig's posts still show.
PressPost? parsePost(String text, {required Host host, required String date, required String slug, DateTime? modified}) {
  if (text.startsWith('\ufeff')) text = text.substring(1);
  final m = _front.firstMatch(text);
  if (m == null) return null;
  final h = <String, String>{};
  for (final line in const LineSplitter().convert(m[1]!)) {
    if (line.trim().isEmpty || line.trimLeft().startsWith('- ')) continue; // list items: no list field is used here
    final kv = _field.firstMatch(line);
    if (kv == null) return null;
    var v = kv[2] ?? '';
    if (v.startsWith('"')) {
      try {
        v = jsonDecode(v) as String;
      } catch (_) {
        return null;
      }
    } else if (v.startsWith("'")) {
      if (v.length < 2 || !v.endsWith("'")) return null;
      v = v.substring(1, v.length - 1).replaceAll("''", "'");
    }
    h[kv[1]!] = v;
  }
  final title = h['title']?.trim() ?? '', author = h['author'] ?? '', summary = h['summary']?.trim() ?? '';
  final at = h['at'] == null ? modified : DateTime.tryParse(h['at']!);
  if (h['kind'] != 'post' || h['date'] != date || !_seat.hasMatch(author) || title.isEmpty || title.length > 200 || summary.length > 400 || at == null) {
    return null;
  }
  return PressPost(
      host: host, date: date, slug: slug, title: title, summary: summary.isEmpty ? null : summary, author: author, at: at, body: text.substring(m.end));
}

/// Where a link in a post goes in the app. Anything else ([pressLink] null) is plain text.
sealed class PressLink {
  const PressLink();
}

class PressWeb extends PressLink {
  const PressWeb(this.url);
  final Uri url;
}

class PressWorkItem extends PressLink {
  const PressWorkItem(this.id);
  final String id;
}

class PressAgent extends PressLink {
  const PressAgent(this.session);
  final String session;
}

class PressPostLink extends PressLink {
  const PressPostLink(this.date, this.slug);
  final String date, slug;
}

PressLink? pressLink(String? href) {
  final u = href == null ? null : Uri.tryParse(href);
  if (u == null) return null;
  if (u.scheme == 'https' || u.scheme == 'http') return PressWeb(u);
  if (u.hasScheme || u.hasAuthority || !u.path.startsWith('/')) return null;
  return switch (u.pathSegments) {
    ['work', 'item', final id] when id.isNotEmpty => PressWorkItem(id),
    ['agents', final session] when _seat.hasMatch(session) => PressAgent(session),
    ['home', final date, 'posts', final slug] when slug.isNotEmpty => PressPostLink(date, slug),
    _ => null,
  };
}
