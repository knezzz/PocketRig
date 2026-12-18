import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/ui/hosts_screen.dart';
import 'package:pocket_rig/ui/kit.dart';
import 'package:pocket_rig/ui/page_column.dart';
import 'package:pocket_rig/ui/project_screen.dart';

import 'golden/fixtures.dart';

void main() {
  for (final (name, width, body) in [
    ('Computers and settings', 390.0, 390.0),
  ]) {
    testWidgets('$name at $width: the header is full width and the body is at most $body wide', (tester) async {
      final store = await installFakes();
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const screen = HostsScreen();
      await tester.pumpWidget(MaterialApp(home: phone(store, screen)));
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.getSize(find.byType(PageHeader)).width, width);
      // Hosts and settings has its title at the pane's edge (after the back button this test's route shows).
      expect(tester.getTopLeft(find.text(name)).dx,
          lessThanOrEqualTo(72),
          reason: 'the title is at the pane edge');
      expect(tester.getSize(find.descendant(of: find.byType(PageColumn), matching: find.byType(ListView)).first).width, body);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });
  }

  testWidgets('the wheel scrolls the page over the side margins too', (tester) async {
    final store = await installFakes();
    tester.view.physicalSize = const Size(1280, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        home: phone(store, Scaffold(body: PageColumn(child: ListView(children: [for (var i = 0; i < 30; i++) SizedBox(height: 60, child: Text('row $i'))]))))));
    await tester.pump(const Duration(milliseconds: 200));
    final list = find.descendant(of: find.byType(PageColumn), matching: find.byType(Scrollable)).first;
    double offset() => tester.state<ScrollableState>(list).position.pixels;
    expect(offset(), 0);
    final margin = Offset(40, tester.getCenter(list).dy);
    expect(tester.getRect(list).left, greaterThan(margin.dx), reason: 'the point is outside the column');
    final pointer = TestPointer(1, PointerDeviceKind.mouse)..hover(margin);
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 120)));
    await tester.pump();
    expect(offset(), greaterThan(0), reason: 'a wheel turn at the far left moved the list');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a page body is the whole pane on the Mac and a PageColumn on the phone', (tester) async {
    tester.view.physicalSize = const Size(1280, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() => isDesktop = false);
    for (final desktop in [true, false]) {
      isDesktop = desktop;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) => pageBody(const SizedBox.expand(key: Key('body'))))));
      expect(tester.getSize(find.byKey(const Key('body'))).width, desktop ? 1280 : pageColumnWidth);
      expect(find.byType(PageColumn), desktop ? findsNothing : findsOneWidget);
    }
  });

  testWidgets('Project on a wide window that is not a Mac: the header (at the left, the rig details header) and the body share one left edge',
      (tester) async {
    final store = await installFakes();
    isDesktop = false;
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: phone(store, const ProjectScreen(path: app))));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    // The header's leftmost control (its back button's box when it has one, else its title).
    final lefts = [
      for (final f in [find.byType(IconButton), find.text('app')])
        for (final e in find.descendant(of: find.byType(PageHeader), matching: f).evaluate()) tester.getTopLeft(find.byWidget(e.widget)).dx,
    ]..sort();
    final title = lefts.first;
    final list = tester.getRect(find.descendant(of: find.byType(PageColumn), matching: find.byType(ListView)).first);
    expect(list.width, lessThan(1280), reason: 'the body is the column, not the whole window');
    expect(list.left + 20, closeTo(title, 1), reason: 'the body\'s 20 gutter starts where the header title does');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the header\'s last icon button ends its glyph's ink on the 20 gutter, the body\'s right edge', (tester) async {
    tester.view.physicalSize = const Size(1000, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: PageHeader(title: 'T', actions: [IconButton(onPressed: () {}, icon: const Icon(Icons.add))]))));
    await tester.pump();
    expect(tester.getRect(find.byIcon(Icons.add)).right - 4, closeTo(1000 - 20, 1), reason: 'the 24 box ends 4 past the gutter: its ink is 4 inside');
  });
}
