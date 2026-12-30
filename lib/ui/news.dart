import 'dart:async';

import 'package:flutter/material.dart';

import '../api/client_cache.dart';
import '../data/fleet.dart';
import '../data/host_store.dart' show isDesktop;
import '../data/press.dart';
import '../main.dart';
import '../models.dart';
import 'chat/message_views.dart' show AssistantBody;
import 'common.dart';
import 'desktop_shell.dart' show detailNavigator, openSeatInShell;
import 'full_message.dart' show QueueMessageView;
import 'host_color.dart' show hostColor;
import 'kit.dart';
import 'open_link.dart';
import 'page_column.dart' show pagePadding;
import 'project_tile.dart';
import 'theme.dart';

/// Has Press read while [child] is on screen: when it comes into view, when the computers change, and every 5 minutes
/// while it stays. Nothing is read while it is hidden or covered.
class NewsWatch extends StatefulWidget {
  const NewsWatch({super.key, required this.child});
  final Widget child;

  static const every = Duration(minutes: 5);

  @override
  State<NewsWatch> createState() => _NewsWatchState();
}

class _NewsWatchState extends State<NewsWatch> {
  Timer? _timer;
  String? _for;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final hosts = AppScope.of(context).hosts;
    final now = TickerMode.valuesOf(context).enabled ? [for (final h in hosts) '${h.id}|${h.address}|${h.daemonPort}'].join(' ') : null;
    if (now == _for) return;
    _for = now;
    _timer?.cancel();
    _timer = null;
    if (now == null) return;
    _timer = Timer.periodic(NewsWatch.every, (_) => _read(context));
    _read(context);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

Future<void> _read(BuildContext context) => press.refresh(AppScope.read(context).hosts);

Listenable _newsListenable(Iterable<Host> hosts) => Listenable.merge([press, fleet, for (final h in hosts) fleet.feedFor(h)]);

/// The posts of [hosts]; an offline computer's are not shown.
List<PressPost> _postsOf(Iterable<Host> hosts) {
  final live = {for (final h in hosts) if (fleet.feedFor(h).error == null) h.id};
  return [for (final p in press.posts) if (live.contains(p.host.id)) p];
}

String _keyOf(PressPost p) => '${p.host.id}/${p.date}/${p.slug}';

String _rigOf(PressPost p) => p.author.substring(p.author.indexOf('@') + 1);

/// The project the author's team works in, on the post's own computer (another computer may have a team of the same
/// name); null when the team is gone or has no folder.
@visibleForTesting
Project? postProject(PressPost p) =>
    fleet.feedFor(p.host).projects.where((x) => x.path != '(no folder)' && x.rigs.any((r) => r.rig.name == _rigOf(p))).firstOrNull;

/// The project's icon; with no project, the letter tile of the team's own name.
Widget _postIcon(PressPost p) {
  final project = postProject(p);
  return ProjectTile(project?.name ?? _rigOf(p), size: 18, host: project == null ? null : p.host, path: project?.path);
}

String _time(PressPost p) {
  final t = p.at.toLocal();
  return '${'${t.hour}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')}';
}

String _day(BuildContext context, PressPost p) {
  final t = p.at.toLocal(), now = appNow();
  // Whole calendar days apart (a day can be 23 or 25 hours long).
  final days = DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(t.year, t.month, t.day)).inDays;
  return days == 0 ? 'Today' : (days == 1 ? 'Yesterday' : MaterialLocalizations.of(context).formatMediumDate(t));
}

/// [icon] author · computer square and name … time.
class _Meta extends StatelessWidget {
  const _Meta(this.post, this.time);
  final PressPost post;
  final String time;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final style = TextStyle(fontSize: 12, color: k.muted);
    Text cut(String s) => Text(s, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    return Row(children: [
      Expanded(
        // The computer's name takes what it needs, up to 45%; the author has the rest.
        child: LayoutBuilder(
          builder: (context, box) => Row(children: [
            _postIcon(post),
            const SizedBox(width: 6),
            Flexible(child: cut(post.author)),
            const SizedBox(width: 12),
            Container(width: 8, height: 8, decoration: BoxDecoration(color: hostColor(post.host, k), borderRadius: BorderRadius.circular(2))),
            const SizedBox(width: 6),
            ConstrainedBox(constraints: BoxConstraints(maxWidth: box.maxWidth * .45), child: cut(post.host.name)),
          ]),
        ),
      ),
      const SizedBox(width: 12),
      Text(time, style: style),
    ]);
  }
}

class _PostRow extends StatelessWidget {
  const _PostRow(this.post, {required this.onTap, this.full = true, this.selected = false});
  final PressPost post;
  final VoidCallback onTap;

  /// The list's row (two lines of title, the summary); else Home's (one line of title).
  final bool full;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return Semantics(
      selected: selected,
      child: Material(
        color: selected ? k.selected : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(post.title, maxLines: full ? 2 : 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: k.ink)),
              if (full && post.summary != null) ...[
                const SizedBox(height: 4),
                Text(post.summary!, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: k.muted)),
              ],
              const SizedBox(height: 4),
              _Meta(post, _time(post)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Home's News: the newest [count] posts of [hosts] and See all; nothing when there are none.
class NewsSection extends StatelessWidget {
  const NewsSection({super.key, required this.hosts, required this.count});
  final List<Host> hosts;
  final int count;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _newsListenable(hosts),
        builder: (context, _) {
          final posts = _postsOf(hosts).take(count).toList();
          if (posts.isEmpty) return const SizedBox.shrink();
          final k = Tokens.of(context);
          void see([PressPost? p]) => detailNavigator(context).push(MaterialPageRoute<void>(
              builder: (_) => p != null && !isDesktop ? PostScreen(p) : NewsScreen(open: p == null ? null : _keyOf(p))));
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: BorderedList(children: [
              Padding(
                padding: const EdgeInsets.only(left: 16, right: 4),
                child: Row(children: [
                  Expanded(child: Semantics(header: true, child: Text('News', style: sectionLabelStyle(context)))),
                  TextButton(
                    style: TextButton.styleFrom(foregroundColor: k.accent, minimumSize: const Size(44, 44)),
                    onPressed: see,
                    child: const Text('See all'),
                  ),
                ]),
              ),
              for (final p in posts) _PostRow(p, full: false, onTap: () => see(p)),
            ]),
          );
        },
      );
}

/// All posts across computers, newest first, by day. A wide Mac window shows the chosen one beside the list.
class NewsScreen extends StatefulWidget {
  const NewsScreen({super.key, this.open});

  /// The post to show beside the list at first (host/date/slug); else the newest.
  final String? open;

  @override
  State<NewsScreen> createState() => _NewsScreenState();
}

class _NewsScreenState extends State<NewsScreen> {
  late String? _open = widget.open;

  @override
  Widget build(BuildContext context) {
    final hosts = AppScope.of(context).hosts;
    return NewsWatch(
      child: Scaffold(
        body: ListenableBuilder(
          listenable: _newsListenable(hosts),
          builder: (context, _) => LayoutBuilder(builder: (context, box) {
            final posts = _postsOf(hosts);
            final split = isDesktop && box.maxWidth >= 720;
            final shown = split ? posts.where((p) => _keyOf(p) == _open).firstOrNull ?? posts.firstOrNull : null;
            final list = Column(children: [
              const PageHeader(title: 'News'),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () => _read(context),
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: pagePadding(),
                    children: _list(context, hosts, posts, shown, split),
                  ),
                ),
              ),
            ]);
            if (!split) return list;
            return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(width: box.maxWidth >= 900 ? 420 : 320, child: list),
              VerticalDivider(width: 1, color: Tokens.of(context).border),
              Expanded(
                child: shown == null
                    ? const SizedBox.shrink()
                    : SingleChildScrollView(key: ValueKey(_keyOf(shown)), padding: const EdgeInsets.fromLTRB(32, 28, 32, 28), child: PostArticle(shown, large: true)),
              ),
            ]);
          }),
        ),
      ),
    );
  }

  List<Widget> _list(BuildContext context, List<Host> hosts, List<PressPost> posts, PressPost? shown, bool split) {
    final k = Tokens.of(context);
    void retry(Host h) {
      fleet.feedFor(h).refresh();
      _read(context);
    }

    final notices = <Widget>[
      for (final h in hosts)
        if (fleet.feedFor(h).error != null)
          _notice(k, '${h.name} is offline', 'Its posts are not shown.', bad: true, retry: () => retry(h))
        else if (press.states[h.id] == PressState.failed)
          _notice(k, 'Not all of ${h.name} could be read', 'Some of its posts may be missing.', retry: () => retry(h))
        else if (press.states[h.id] == PressState.unsupported)
          _notice(k, '${h.name} has no posts', 'Its OpenRig can\'t show them: it may be too old, or have no workspace.'),
    ];
    final days = <String, List<PressPost>>{};
    for (final p in posts) {
      (days[_day(context, p)] ??= []).add(p);
    }
    final reading = hosts.any((h) => fleet.feedFor(h).error == null && press.states[h.id] == null);
    return [
      for (final n in notices) Padding(padding: const EdgeInsets.only(bottom: 8), child: n),
      for (final MapEntry(key: day, value: ofDay) in days.entries) ...[
        SectionLabel(day),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: BorderedList(children: [
            for (final p in ofDay)
              _PostRow(p, selected: shown != null && _keyOf(p) == _keyOf(shown), onTap: () {
                if (split) {
                  setState(() => _open = _keyOf(p));
                } else {
                  detailNavigator(context).push(MaterialPageRoute<void>(builder: (_) => PostScreen(p)));
                }
              }),
          ]),
        ),
      ],
      if (posts.isEmpty && reading)
        const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator()))
      else if (posts.isEmpty && notices.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 48),
          child: Column(children: [
            Text('No recent posts', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: k.ink)),
            const SizedBox(height: 6),
            Text('Teams write posts here, usually one a day.', textAlign: TextAlign.center, style: TextStyle(fontSize: kText, color: k.muted)),
          ]),
        ),
    ];
  }

  Widget _notice(Tokens k, String title, String sub, {bool bad = false, VoidCallback? retry}) => Panel(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(children: [
          Icon(bad ? Icons.cloud_off : Icons.info_outline, size: 20, color: bad ? k.kill : k.muted),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: bad ? k.kill : k.muted)),
              Text(sub, style: TextStyle(fontSize: 13, color: k.muted)),
            ]),
          ),
          if (retry != null) TextButton(onPressed: retry, style: TextButton.styleFrom(minimumSize: const Size(44, 44)), child: const Text('Retry')),
        ]),
      );
}

/// A post in full. Its body is an agent's text: the chat's Markdown (no remote images), with the links [pressLink]
/// names; any other stands as plain text.
class PostArticle extends StatelessWidget {
  const PostArticle(this.post, {super.key, this.large = false});
  final PressPost post;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final article = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: Text(post.title, style: TextStyle(fontSize: large ? 22 : 19, height: 1.3, fontWeight: FontWeight.w600, color: k.ink))),
        const SizedBox(height: 12),
        ListenableBuilder(listenable: _newsListenable([post.host]), builder: (context, _) => _Meta(post, '${_day(context, post)} ${_time(post)}')),
        const SizedBox(height: 12),
        if (post.summary != null) Text(post.summary!, style: TextStyle(fontSize: kText, height: 1.45, color: k.muted)),
        const SizedBox(height: 12),
        Divider(height: 1, color: k.border),
        const SizedBox(height: 12),
        AssistantBody(post.body,
            renderMermaid: false,
            linkShown: (href) => pressLink(href) != null,
            onLink: (href) => openPressLink(context, post.host, href)),
      ]),
    );
    // As the chat: on the Mac one selection across the blocks.
    return Align(alignment: Alignment.topLeft, child: isDesktop ? SelectionArea(child: article) : article);
  }
}

class PostScreen extends StatelessWidget {
  const PostScreen(this.post, {super.key});
  final PressPost post;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(children: [
          const PageHeader(title: 'News'),
          Expanded(child: SingleChildScrollView(padding: pagePadding(), child: PostArticle(post))),
        ]),
      );
}

/// Opens a link of a post on [host]. What it names may be gone: then a toast says so and the post stays.
Future<void> openPressLink(BuildContext context, Host host, String href) async {
  void gone(String what) => toast(context, '$what can\'t be opened. It may be gone.', kind: ToastKind.info);
  void push(Widget page) => detailNavigator(context).push(MaterialPageRoute<void>(builder: (_) => page));
  switch (pressLink(href)) {
    case PressWeb(:final url):
      openLink(context, url);
    case PressWorkItem(:final id):
      final api = cachedClient(host);
      QueueItem? item;
      try {
        item = await api.queueItem(id);
      } catch (_) {}
      if (!context.mounted) return;
      if (item == null) return gone('That work item');
      push(Scaffold(
        body: Column(children: [
          const PageHeader(title: 'Work item'),
          Expanded(child: SingleChildScrollView(padding: pagePadding(), child: QueueMessageView(api: api, id: id, summary: item.summary))),
        ]),
      ));
    case PressAgent(:final session):
      for (final p in fleet.feedFor(host).projects) {
        for (final r in p.rigs) {
          final seat = r.seats.where((s) => s.sessionName == session).firstOrNull;
          if (seat != null) return openSeatInShell(context, host, r.rig.name, seat);
        }
      }
      gone('That agent');
    case PressPostLink(:final date, :final slug):
      final post = await press.find(host, date, slug);
      if (!context.mounted) return;
      if (post == null) return gone('That post');
      push(PostScreen(post));
    case null:
  }
}
