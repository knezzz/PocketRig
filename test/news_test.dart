import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' show MockClient;
import 'package:pocket_rig/api/openrig_client.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/data/host_store.dart';
import 'package:pocket_rig/data/press.dart';
import 'package:pocket_rig/main.dart' show AppScope;
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/desktop_shell.dart' show AppShell;
import 'package:pocket_rig/ui/news.dart';
import 'package:pocket_rig/ui/theme.dart';

import 'golden/fixtures.dart';

RigWithSeats rigAt(String name, String cwd) => RigWithSeats(
    Rig.fromJson({'rigId': 'r-$name', 'name': name}), [Seat.fromJson({'rigName': name, 'logicalId': 'lead', 'cwd': cwd, 'canonicalSessionName': 'lead@$name'})]);

PressPost by(Host host, String author) => PressPost(host: host, date: '2030-01-01', slug: 'a', title: 'T', author: author, at: DateTime(2030), body: '');

/// Pumps [screen] as a page of the app on the fake host.
Future<void> show(WidgetTester tester, HostStore store, Widget screen) async {
  await tester.pumpWidget(MaterialApp(theme: buildTheme(Tokens.light, Brightness.light), home: phone(store, screen)));
  await settle(tester);
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Taps the words [link] inside the post's text.
Future<void> tapLink(WidgetTester tester, String link) async {
  final text = find.textContaining(link, findRichText: true);
  expect(text, findsWidgets);
  await tester.tapOnText(find.textRange.ofSubstring(link));
  await settle(tester);
}

void main() {
  late HostStore store;
  setUp(() async => store = await installFakes());

  testWidgets('the icon comes from the team on the post\'s own computer; none when the team is gone', (tester) async {
    fleet.feedFor(homelab).rigs = [rigAt('demo', '/code/shop')];
    fleet.feedFor(macbook).rigs = [rigAt('demo', '/code/docs')];
    final hosts = [homelab, macbook];
    expect(postProject(by(homelab, 'lead@demo'), hosts)!.path, '/code/shop');
    expect(postProject(by(macbook, 'lead@demo'), hosts)!.path, '/code/docs');
    expect(postProject(by(homelab, 'lead@gone'), hosts), isNull);
    expect(postProject(by(homelab, 'lead@demo'), [macbook]), isNull); // its computer was removed
  });

  testWidgets('Home has no section without posts, and the newest ones with them', (tester) async {
    await show(tester, store, Scaffold(body: NewsWatch(child: NewsSection(hosts: [homelab], count: 2))));
    expect(find.text('News'), findsNothing);
    addNewsPosts();
    press = Press();
    await show(tester, store, Scaffold(body: NewsWatch(key: UniqueKey(), child: NewsSection(hosts: [homelab], count: 2))));
    expect(find.text('News'), findsOneWidget);
    expect(find.text('See all'), findsOneWidget);
    expect(find.text('Nightly build is green again'), findsOneWidget);
    expect(find.text('Docs: the setup page was rewritten'), findsNothing);
  });

  testWidgets('nothing is read while hidden, and it reads when it shows', (tester) async {
    addNewsPosts();
    Widget at(bool visible) => Scaffold(body: TickerMode(enabled: visible, child: const NewsWatch(child: SizedBox())));
    await show(tester, store, at(false));
    await tester.pump(NewsWatch.every * 2);
    expect(press.states, isEmpty);
    await show(tester, store, at(true));
    expect(press.states[homelab.id], PressState.posts);
    await show(tester, store, at(false));
    pressFiles = {};
    await tester.pump(NewsWatch.every * 2);
    expect(press.states[homelab.id], PressState.posts); // not asked again
  });

  testWidgets('the list: days, the icon of each post, an offline computer named', (tester) async {
    addNewsPosts();
    await show(tester, store, const NewsScreen());
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.text('ops@scripts'), findsOneWidget);
    expect(find.text('macbook is offline'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('empty, and a computer that can\'t show posts', (tester) async {
    pressFiles = {};
    await show(tester, store, const NewsScreen());
    expect(find.text('macbook is offline'), findsOneWidget);
    expect(find.text('No recent posts'), findsOneWidget);
    await store.remove(macbook.id);
    pressUnsupported = true;
    press = Press();
    await show(tester, store, NewsScreen(key: UniqueKey()));
    expect(find.text('homelab has no posts'), findsOneWidget);
    expect(find.text('No recent posts'), findsNothing);
  });

  testWidgets('a renamed computer shows its new name; a removed one\'s open post keeps to itself', (tester) async {
    addNewsPosts();
    // The work item the post links, so only the missing computer can keep it from opening.
    queueAdded.add({'qitemId': 'b2', 'summary': 'Refund endpoint', 'state': 'pending'});
    await show(tester, store, const NewsScreen());
    await store.upsert(Host(id: homelab.id, name: 'attic', address: homelab.address, sshUser: homelab.sshUser));
    await settle(tester);
    expect(find.text('attic'), findsWidgets);
    expect(find.text('homelab'), findsNothing);
    await tester.tap(find.textContaining('Refund endpoint'));
    await settle(tester);
    await store.remove(homelab.id);
    await settle(tester);
    openPressLink(tester.element(find.byType(PostArticle)), homelab.id, '/work/item/b2');
    await tester.pump();
    expect(find.textContaining('can\'t be opened'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a newer post does not replace the one being read', (tester) async {
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    addNewsPosts();
    await show(tester, store, const NewsScreen());
    addPost(const Duration(minutes: 1), 'later', author: 'lead@conveyor', title: 'Something newer');
    await press.refresh(store.hosts);
    await settle(tester);
    expect(find.textContaining('Refund endpoint'), findsNWidgets(2)); // its row and beside the list
    expect(find.text('Something newer'), findsOneWidget);
  });

  testWidgets('a computer that answers again is read at once', (tester) async {
    addNewsPosts();
    homelabDown = true;
    fleet.feedFor(homelab).refresh();
    await show(tester, store, const NewsScreen());
    expect(find.text('Nightly build is green again'), findsNothing);
    homelabDown = false;
    fleet.feedFor(homelab).refresh();
    await settle(tester);
    expect(find.text('Nightly build is green again'), findsOneWidget);
  });

  testWidgets('a second visit within a minute does not read again', (tester) async {
    addNewsPosts();
    Widget at(bool visible) => Scaffold(body: TickerMode(enabled: visible, child: const NewsWatch(child: SizedBox())));
    await show(tester, store, at(true));
    pressFiles = {};
    await show(tester, store, at(false));
    await show(tester, store, at(true));
    expect(press.states[homelab.id], PressState.posts);
  });

  testWidgets('a hidden section does not follow the posts', (tester) async {
    addNewsPosts();
    await show(tester, store, Scaffold(body: TickerMode(enabled: false, child: NewsSection(hosts: [homelab], count: 2))));
    await press.refresh(store.hosts);
    await settle(tester);
    expect(find.text('News'), findsNothing);
  });

  testWidgets('after an address edit nothing goes to the old address', (tester) async {
    isDesktop = true;
    AppShell.debugStartOnTeams = true;
    addTearDown(() {
      isDesktop = false;
      AppShell.debugStartOnTeams = false;
    });
    final asked = <String>[];
    final fake = OpenRigClient.factory;
    OpenRigClient.factory = (h) {
      if (h.id != homelab.id) return fake(h);
      final daemon = fakeDaemon(h);
      return OpenRigClient(h, httpClient: MockClient((req) async {
        asked.add(req.url.host);
        return http.Response.fromStream(await daemon.send(http.Request(req.method, req.url)));
      }), eventSource: ({rigId, replay, lastEventId}) => const Stream.empty());
    };
    addNewsPosts();
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppScope(store: store, child: MaterialApp(theme: buildTheme(Tokens.light, Brightness.light), home: const AppShell())));
    await settle(tester);
    expect(find.text('See all'), findsOneWidget);

    // The sidebar's Fleet.sync reports 'setState() called during build' on any edit, with or without News.
    final report = FlutterError.onError!;
    FlutterError.onError = (d) {
      if (!'${d.exception}'.contains('called during build')) report(d);
    };
    asked.clear();
    await store.upsert(Host(id: homelab.id, name: homelab.name, address: 'moved.example', sshUser: homelab.sshUser));
    await settle(tester);
    FlutterError.onError = report;
    expect(asked, contains('moved.example'));
    expect(asked, isNot(contains(homelab.address)));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });

  group('links', () {
    // As the Mac: a phone's text is selectable, which a test can't tap a word of.
    setUp(() => isDesktop = true);
    tearDown(() => isDesktop = false);

    Future<void> open(WidgetTester tester, String body) async {
      pressFiles = {};
      addPost(const Duration(hours: 1), 'other', title: 'The other post', author: 'lead@conveyor', body: 'Its text.');
      final date = pressFiles!.keys.single.split('/')[2];
      addPost(const Duration(minutes: 1), 'main', title: 'Links', author: 'lead@conveyor', body: body.replaceAll('DATE', date));
      await show(tester, store, const NewsScreen());
    }

    testWidgets('another post opens', (tester) async {
      await open(tester, '[see it](/home/DATE/posts/other)');
      await tapLink(tester, 'see it');
      expect(find.text('Its text.', findRichText: true), findsOneWidget);
    });

    testWidgets('a work item opens; one that is gone leaves the post', (tester) async {
      await open(tester, '[the item](/work/item/b-none)');
      await tapLink(tester, 'the item');
      expect(find.textContaining('can\'t be opened'), findsOneWidget);
      expect(find.text('Links'), findsNWidgets(2));
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('an agent that is gone leaves the post', (tester) async {
      await open(tester, '[the agent](/agents/nobody@conveyor)');
      await tapLink(tester, 'the agent');
      expect(find.textContaining('That agent'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('an email address is plain text', (tester) async {
      await open(tester, 'Ask a@example.com, <b@example.com> or <mailto:c@example.com>.');
      final linked = <String>[];
      for (final text in tester.widgetList<RichText>(find.byType(RichText))) {
        text.text.visitChildren((span) {
          if (span is TextSpan && span.style?.decoration == TextDecoration.underline) linked.add(span.toPlainText());
          return true;
        });
      }
      expect(linked, isEmpty);
      expect(find.textContaining('mailto:c@example.com', findRichText: true), findsOneWidget);
    });

    testWidgets('anything else is plain text, and the chat keeps its links', (tester) async {
      await open(tester, 'Read [the notes](/files/notes.md) and [the site](https://example.com).');
      final styles = <String, TextDecoration?>{};
      for (final text in tester.widgetList<RichText>(find.byType(RichText))) {
        text.text.visitChildren((span) {
          if (span is TextSpan && span.text != null) styles[span.text!.trim()] = span.style?.decoration;
          return true;
        });
      }
      expect(styles['the site'], TextDecoration.underline);
      expect(styles.keys.where((t) => t.contains('the notes')), isNotEmpty);
      expect(styles.entries.where((e) => e.key.contains('the notes')).map((e) => e.value), isNot(contains(TextDecoration.underline)));
    });
  });

  for (final (name, scale) in [('320 wide', 1.0), ('320 wide, text twice as big', 2.0)]) {
    testWidgets('fits $name', (tester) async {
      addNewsPosts();
      await show(
          tester,
          store,
          Builder(
              builder: (context) => Center(
                  child: MediaQuery(
                      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
                      child: const SizedBox(width: 320, child: NewsScreen())))));
      expect(tester.takeException(), isNull);
      await tester.tap(find.textContaining('Refund endpoint'));
      await settle(tester);
      expect(tester.takeException(), isNull);
    });
  }
}
