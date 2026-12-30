import 'dart:convert';
import 'dart:math';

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

  PressPost on(Host h) => identical(h, host)
      ? this
      : PressPost(host: h, date: date, slug: slug, title: title, summary: summary, author: author, at: at, body: body);
}

/// What one computer's Press gave. [none] is a computer with no posts. [failed] is one that couldn't be read, or not all
/// of it: [Press.posts] still has what could be, and what it gave before.
enum PressState { posts, none, unsupported, failed }

/// The one source of posts. It reads only when a view calls [refresh]: no timer, nothing while no view shows it.
class Press extends ChangeNotifier {
  /// How many of the newest posts are kept, and how many of the newest day folders are looked in for them.
  static const latest = 30, days = 30;

  /// Newest first, across the computers of the last [refresh].
  List<PressPost> posts = const [];

  /// By host id; a computer not read yet has none. A new map each time it changes.
  Map<String, PressState> states = const {};

  var _hosts = <String, Host>{};
  final _byHost = <String, List<PressPost>>{};

  /// Parsed files by host and path, read again only when their time or size changes. A null post is a file that
  /// can't be shown.
  final _files = <String, ({String stamp, PressPost? post})>{};

  /// The reads under way, by computer and address: asking again shares one.
  final _reading = <String, Future<void>>{};

  static String _key(Host h) => '${h.id}|${h.address}|${h.daemonPort}';

  DateTime? _readAt;
  String _readFor = '';

  /// Whether these computers were asked under a minute ago: a view that only comes back into sight need not ask again.
  bool readLately(List<Host> hosts) =>
      _readAt != null && DateTime.now().difference(_readAt!) < const Duration(minutes: 1) && _readFor == hosts.map(_key).join(' ');

  /// Each computer's posts are published as it finishes. Done when all of [hosts] are.
  /// Every view passes ALL connected computers and filters posts itself: a subset removes the others for everyone.
  Future<void> refresh(List<Host> hosts) async {
    final next = {for (final h in hosts) h.id: h};
    final changed = _hosts.entries.any((e) => !identical(next[e.key], e.value));
    _hosts = next;
    _readAt = DateTime.now();
    _readFor = hosts.map(_key).join(' ');
    _byHost.removeWhere((id, _) => !next.containsKey(id));
    states = {for (final MapEntry(:key, :value) in states.entries) if (next.containsKey(key)) key: value};
    final reads = Future.wait([
      for (final h in hosts)
        _reading[_key(h)] ??= _read(h).whenComplete(() {
          _reading.remove(_key(h));
        }),
    ]);
    // Never during the caller's own call: a view may ask from initState while another already listens.
    if (changed) {
      await null;
      _publish();
    }
    await reads;
  }

  void _publish() {
    posts = ([
      for (final MapEntry(:key, :value) in _byHost.entries)
        for (final p in value) p.on(_hosts[key]!),
    ]..sort((a, b) => b.at.compareTo(a.at)))
        .take(latest)
        .toList();
    notifyListeners();
  }

  /// The post a link names, also one older than [posts] holds; null when it isn't there or can't be read.
  /// shortcut: looks among the [latest] last written of that day.
  Future<PressPost?> find(Host host, String date, String slug) async {
    bool named(PressPost p) => p.host.id == host.id && p.date == date && p.slug == slug;
    final kept = posts.where(named).firstOrNull;
    if (kept != null) return kept;
    final day = <PressPost>[];
    try {
      await _readDay(cachedClient(host), host, date, day);
    } catch (_) {}
    return day.where(named).firstOrNull;
  }

  Future<void> _read(Host host) async {
    await null; // nothing is published before refresh has returned to its caller
    PressState state;
    List<PressPost>? found;
    try {
      final api = cachedClient(host);
      // A Press folder configured elsewhere in Studio isn't followed: it reads as no posts.
      final root = await api.workspaceFiles('list', 'project/press');
      if (root.status != 200) {
        state = _why(root);
        if (state != PressState.failed) found = const [];
      } else {
        final folders = [for (final e in _entries(root.json)) if (e['type'] == 'dir' && _realDate('${e['name']}')) '${e['name']}']
          ..sort((a, b) => b.compareTo(a));
        var read = <PressPost>[];
        // Days not read whole. After a dropped connection or a timeout the computer is not asked again: each step
        // could take 30 s more.
        final missed = <String>{};
        var lost = false;
        for (final day in folders.take(days)) {
          if (!lost && read.length >= latest) break;
          try {
            if (lost || !await _readDay(api, host, day, read)) missed.add(day);
          } catch (_) {
            lost = true;
            missed.add(day);
          }
        }
        if (missed.isNotEmpty) {
          // What was shown from those days stays.
          final have = {for (final p in read) '${p.date}/${p.slug}'};
          read = ([
            ...read,
            ...?_byHost[host.id]?.where((p) => missed.contains(p.date) && !have.contains('${p.date}/${p.slug}')),
          ]..sort((a, b) => b.at.compareTo(a.at)))
              .take(latest)
              .toList();
        }
        state = missed.isNotEmpty ? PressState.failed : (read.isEmpty ? PressState.none : PressState.posts);
        if (missed.isEmpty || read.isNotEmpty) found = read;
      }
    } catch (_) {
      state = PressState.failed; // keeps the posts it gave last
    }
    // Removed or re-addressed while it was read: this answer is nobody's.
    final now = _hosts[host.id];
    if (now == null || _key(now) != _key(host)) return;
    states = {...states, host.id: state};
    if (found != null) _byHost[host.id] = found;
    _publish();
  }

  /// A missing folder is no posts; a daemon without the route, or with no workspace root, is unsupported.
  static PressState _why(({int status, Object? json}) r) {
    final j = r.json, error = j is Map ? j['error'] : null;
    if (error == 'stat_failed' && '${(j as Map)['message']}'.contains('ENOENT')) return PressState.none;
    if (error == 'root_unknown' || error == 'files_routes_unavailable' || (r.status == 404 && error == null)) return PressState.unsupported;
    return PressState.failed;
  }

  static final _name = RegExp(r'^([a-z0-9][a-z0-9-]{0,63}?)(?:\.r([2-9]|[1-9]\d{1,3}))?\.md$');
  static const _maxBytes = 1024 * 1024;

  static List<Map> _entries(Object? json) => json is Map && json['entries'] is List ? (json['entries'] as List).whereType<Map>().toList() : const [];

  /// Adds [day]'s posts to [into], most recently written first, until it holds [latest]. False when some of the day
  /// couldn't be read; throws when the computer stopped answering, with what it did give already added.
  Future<bool> _readDay(OpenRigClient api, Host host, String day, List<PressPost> into) async {
    final dir = 'project/press/$day/posts';
    final listed = await api.workspaceFiles('list', dir);
    if (listed.status != 200) return _why(listed) == PressState.none; // none: a day with journals only
    // Every revision of each post, newest first.
    final revisions = <String, List<(int, Map)>>{};
    for (final e in _entries(listed.json)) {
      final m = _name.firstMatch('${e['name']}');
      if (e['type'] != 'file' || m == null || (e['size'] is num && e['size'] > _maxBytes)) continue;
      (revisions[m[1]!] ??= []).add((int.parse(m[2] ?? '1'), e));
    }
    for (final revs in revisions.values) {
      revs.sort((a, b) => b.$1.compareTo(a.$1));
    }
    String written(String slug) => '${revisions[slug]!.first.$2['mtime']}';
    final slugs = revisions.keys.toList()..sort((a, b) => written(b).compareTo(written(a)));

    var whole = true, lost = false;
    Future<PressPost?> newest(String slug) async {
      for (final (_, e) in revisions[slug]!) {
        final path = '$dir/${e['name']}', key = '${host.id}|$path', stamp = '${e['mtime']}|${e['size']}';
        var had = _files[key];
        if (had == null || had.stamp != stamp) {
          ({int status, Object? json})? r;
          try {
            if (!lost) r = await api.workspaceFiles('read', path);
          } catch (_) {
            lost = true;
          }
          final j = r?.json;
          if (r?.status != 200 || j is! Map) {
            // Not remembered, so read again next time. An older revision must not stand in as current.
            whole = false;
            return had?.post ?? _byHost[host.id]?.where((p) => p.date == day && p.slug == slug).firstOrNull;
          }
          final post = j['truncated'] == true || j['content'] is! String
              ? null
              : parsePost(j['content'] as String, host: host, date: day, slug: slug, modified: DateTime.tryParse('${e['mtime']}'));
          had = _files[key] = (stamp: stamp, post: post);
        }
        if (had.post case final post?) return post;
      }
      return null;
    }

    for (var i = 0; i < slugs.length && into.length < latest;) {
      final batch = slugs.skip(i).take(min(6, latest - into.length)).toList();
      i += batch.length;
      into.addAll((await Future.wait(batch.map(newest))).nonNulls);
      if (lost) throw OpenRigException('${host.address} stopped answering');
    }
    return whole;
  }
}

Press press = Press(); // replaced by tests

final _front = RegExp(r'^---[ \t]*\r?\n([\s\S]*?)\r?\n---[ \t]*(?:\r?\n|$)');
// No trailing-space part: with one, a long run of spaces takes quadratic time. The value is trimmed in code.
final _field = RegExp(r'^([A-Za-z][A-Za-z0-9_]*):(?:[ \t](.*))?$');
final _seat = RegExp(r'^[A-Za-z0-9][\w.-]*@[A-Za-z0-9][\w.-]*$');
final _slug = RegExp(r'^[a-z0-9][a-z0-9-]{0,63}$');
final _workId = RegExp(r'^[A-Za-z0-9][\w-]*$');
final _date = RegExp(r'^\d{4}-\d{2}-\d{2}$');
final _iso = RegExp(r'^\d{4}-\d{2}-\d{2}T(?:[01]\d|2[0-3]):[0-5]\d(?::[0-5]\d(?:\.\d{1,9})?)?(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)$');

/// A day that exists: DateTime would roll 2030-13-45 over into another.
bool _realDate(String d) => _date.hasMatch(d) && DateTime.tryParse('${d}T00:00:00Z')?.toIso8601String().startsWith(d) == true;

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
    var v = (kv[2] ?? '').trim();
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
  final time = h['at'];
  final at = time == null
      ? modified
      : (_iso.hasMatch(time) && _realDate(time.substring(0, 10)) ? DateTime.tryParse(time) : null);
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
  if (u.scheme == 'https' || u.scheme == 'http') return u.host.isEmpty ? null : PressWeb(u);
  if (u.hasScheme || u.hasAuthority || !u.path.startsWith('/')) return null;
  final List<String> path;
  try {
    path = u.pathSegments;
  } catch (_) {
    return null; // bad percent-encoding
  }
  return switch (path) {
    ['work', 'item', final id] when _workId.hasMatch(id) => PressWorkItem(id),
    ['agents', final session] when _seat.hasMatch(session) => PressAgent(session),
    ['home', final date, 'posts', final slug] when _realDate(date) && _slug.hasMatch(slug) => PressPostLink(date, slug),
    _ => null,
  };
}
