import 'dart:convert';

import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart' show HostStore, isDesktop;
import 'package:pocket_rig/data/plugin_install.dart' show loadCatalog;
import 'package:pocket_rig/data/plugins.dart';
import 'package:pocket_rig/main.dart' show AppScope;
import 'package:pocket_rig/ssh/ssh_exec.dart';
import 'package:pocket_rig/ui/computer_page.dart';
import 'package:pocket_rig/ui/hosts_screen.dart';
import 'package:pocket_rig/ui/kit.dart' show RowTile;
import 'package:pocket_rig/ui/plugin_tab.dart' show pluginReorder;
import 'package:pocket_rig/ui/plugins_screen.dart';
import 'package:pocket_rig/ui/tab_strip.dart';
import 'package:pocket_rig/ui/theme.dart';

import 'golden/fixtures.dart';

String _manifest(String id, String title, {List<String> on = const ['rig']}) => jsonEncode({
      'id': id,
      'name': title,
      'description': '$title does things.',
      'version': '2',
      'tabs': [
        {'id': 't', 'title': '$title tab', 'on': on, 'render': 'markdown', 'run': 'run-$id --secret-flag'},
      ],
    });

void main() {
  late List<String> ran;
  late String listing;
  // The asset manifest caches its first read: take it here, in real time, not inside a test's fake clock.
  setUpAll(loadCatalog);
  setUp(() {
    ran = [];
    listing = '@@/p/alpha\n${_manifest('alpha', 'Alpha')}\n@@/p/beta\n${_manifest('beta', 'Beta')}\n@@/p/oops\n{nope\n';
    pluginStore.clear();
  });
  tearDown(() {
    SshExec.debugConnect = null;
    pluginStore.clear();
  });

  /// After installFakes, which sets its own fake host. [answer] handles anything that is not the plugin listing.
  void fakeHost([String Function(String)? answer]) => SshExec.debugConnect = (h) async => SshExec.fake((c) async {
        ran.add(c);
        if (c.contains('plugin.json') && c.contains('@@')) return listing;
        return answer?.call(c) ?? '';
      });

  Future<HostStore> open(WidgetTester tester, {String Function(String)? answer, bool catalog = false}) async {
    final store = await installFakes();
    fakeHost(answer);
    // The fixture has two hosts; one section is enough here.
    final others = [for (final h in store.all.skip(1)) h];
    for (final h in others) {
      h.enabled = false;
    }
    addTearDown(() {
      for (final h in others) {
        h.enabled = true;
      }
    });
    addTearDown(() => store.all.first
      ..pluginsOff = {}
      ..pluginOrder = {});
    await tester.binding.setSurfaceSize(const Size(500, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: phone(store, const PluginsScreen())));
    await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: catalog ? 300 : 20))); // the bundled catalog reads real assets
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    return store;
  }

  secretTests();

  testWidgets('a computer\'s page has a Plugins tab with that computer\'s plugins, and Settings no longer has the row', (tester) async {
    final store = await installFakes();
    fakeHost();
    await tester.pumpWidget(MaterialApp(home: phone(store, const HostsScreen())));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Plugins'), findsNothing);
    await tester.pumpWidget(MaterialApp(home: phone(store, ComputerPage(host: store.hosts.first, tab: ComputerTab.plugins))));
    await tester.pumpAndSettle();
    expect(find.byType(PluginsScreen), findsOneWidget);
    expect(tester.widget<PluginsScreen>(find.byType(PluginsScreen)).forHost?.id, store.hosts.first.id);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('lists the host\'s plugins; a broken one says why and has no switch; off hides its tabs and is kept', (tester) async {
    final store = await open(tester);
    expect(find.text('Alpha'), findsWidgets, reason: 'its row, and its tab in the order list');
    expect(find.text('Team tab'), findsNWidgets(2), reason: 'a row says where the plugin shows, in plain words');
    expect(find.text('Unusable'), findsOneWidget);
    expect(find.text('plugin.json is not valid JSON'), findsOneWidget);
    expect(find.text('On ${store.active!.name} · 3'), findsOneWidget);
    expect(find.byType(Switch), findsNWidgets(2), reason: 'a switch for each usable plugin only');
    expect(tester.getRect(find.byTooltip('Look again on ${store.active!.name}')).height, lessThanOrEqualTo(44), reason: 'the refresh button sits in the slot the spinner uses');
    expect(find.byType(ListTile), findsNothing, reason: 'rows are RowTiles');

    final host = store.active!;
    expect(pluginTabsFor(host, PluginScreen.rig, pluginStore.pluginsOf(host)).map((t) => t.key), ['alpha/t', 'beta/t']);
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(find.text('Delete plugin…'), findsNothing, reason: 'the switch only switches');
    expect(find.text('Team tab · off'), findsOneWidget);
    expect(host.pluginsOff, {'alpha'});
    expect(pluginTabsFor(host, PluginScreen.rig, pluginStore.pluginsOf(host)).map((t) => t.key), ['beta/t']);
    expect(store.all.first.toJson()['pluginsOff'], ['alpha'], reason: 'saved with the host');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a screen\'s tab bar: a long press and drag moves a plugin tab and keeps the order for that screen', (tester) async {
    final store = await open(tester);
    final host = store.active!;
    expect(find.textContaining('Tab order'), findsNothing, reason: 'the order is no longer set here');
    await tester.pumpWidget(AppScope(
      store: store,
      child: MaterialApp(
        theme: buildTheme(Tokens.light, Brightness.light),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: pluginStore,
            builder: (context, _) {
              final plugins = pluginTabsFor(host, PluginScreen.rig, pluginStore.pluginsOf(host));
              return TabStrip<String>(
                values: ['agents', for (final p in plugins) p.key],
                labels: ['Agents', for (final p in plugins) p.title],
                selected: 'agents',
                onChanged: (_) {},
                reorder: pluginReorder(context, host, PluginScreen.rig, plugins),
              );
            },
          ),
        ),
      ),
    ));
    Future<void> drag(String from, String to) async {
      final g = await tester.startGesture(tester.getCenter(find.text(from)));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await g.moveTo(tester.getCenter(find.text(to)));
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();
    }

    await drag('Beta tab', 'Agents');
    expect(host.pluginOrder, isEmpty, reason: 'built-in tabs stay first');
    await drag('Beta tab', 'Alpha tab');
    expect(host.pluginOrder['rig'], ['beta/t', 'alpha/t']);
    expect(host.pluginOrder.containsKey('agent'), isFalse, reason: 'the order is per screen');
    expect(tester.getCenter(find.text('Beta tab')).dx, lessThan(tester.getCenter(find.text('Alpha tab')).dx));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('available in the app: the built-in plugins not on the host are listed, and Install copies one there', (tester) async {
    await open(tester, catalog: true);
    expect(find.text('Available in the app'), findsOneWidget);
    expect(find.text('Artifacts'), findsOneWidget);
    expect(find.text('Plannotator'), findsOneWidget);
    ran.clear();
    await tester.tap(find.descendant(of: find.widgetWithText(RowTile, 'Plannotator'), matching: find.text('Install')));
    await tester.pumpAndSettle();
    expect(ran.any((c) => c.contains('mkdir -p') && c.contains('plugins/plannotator')), isTrue);
    expect(ran.any((c) => c.contains('mv -f') && c.contains('plugin.json')), isTrue);
    expect(ran.last, contains('plugin.json'), reason: 'looks at the host again after installing');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('one host at a time: the switcher shows the other host\'s plugins', (tester) async {
    final store = await open(tester);
    final other = store.all[1]..enabled = true;
    pluginStore.seed(other, [Plugin(id: 'delta', dir: '/p/delta', name: 'Delta', problem: 'name is missing')]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Delta'), findsNothing);
    await tester.pumpWidget(MaterialApp(home: phone(store, const PluginsScreen(key: ValueKey(2)))));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text(other.name));
    await tester.pumpAndSettle();
    expect(find.text('Delta'), findsOneWidget);
    expect(find.text('Alpha'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a newer built-in version marks the row UPDATE', (tester) async {
    listing = '@@/p/artifacts\n${_manifest('artifacts', 'Artifacts')}\n'; // version 2; the app carries a later one
    await open(tester, catalog: true);
    expect(find.text('Update'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a wide window: the plugin sits beside the list, and a row picks which one', (tester) async {
    final store = await open(tester);
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    await tester.pumpWidget(MaterialApp(home: phone(store, const PluginsScreen(key: ValueKey(2)), width: 1200, height: 900)));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('run-alpha --secret-flag'), findsOneWidget, reason: 'the first plugin to start with');
    expect(find.text('Team · tab 1 of 2'), findsOneWidget);
    await tester.tap(find.text('Beta').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('run-beta --secret-flag'), findsOneWidget);
    expect(find.textContaining('run-alpha'), findsNothing);
    expect(tester.getRect(find.text('Delete plugin…')).right, greaterThan(1100), reason: 'Delete hugs the right edge');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a wide window with no plugin installed: the list alone, no rule with an empty right half', (tester) async {
    listing = '';
    final store = await open(tester);
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    await tester.pumpWidget(MaterialApp(home: phone(store, const PluginsScreen(key: ValueKey(3)), width: 1200, height: 900)));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('No plugins yet'), findsOneWidget);
    expect(tester.getSize(find.byType(ListView).first).width, 1200, reason: 'the list takes the whole width');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('list and page side by side only from 880; at 880 nothing runs over, a long name and token included', (tester) async {
    listing = '@@/p/alpha\n##git\n${jsonEncode({
          'id': 'alpha',
          'name': 'Averyveryveryveryveryveryverylongpluginname',
          'secret': {'label': 'Alpha project access token'},
          'tabs': [
            {'id': 't', 'title': 'T', 'on': ['rig'], 'render': 'markdown', 'run': 'x'},
          ],
        })}\n';
    final store = await open(tester);
    for (final (width, split) in [(879.0, false), (880.0, true)]) {
      await tester.binding.setSurfaceSize(Size(width, 900));
      await tester.pumpWidget(MaterialApp(home: phone(store, PluginsScreen(key: ValueKey(width)), width: width, height: 900)));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Where it shows'), split ? findsOneWidget : findsNothing, reason: '$width');
      expect(tester.takeException(), isNull, reason: 'no overflow at $width');
    }
    expect(tester.getRect(find.text('Delete plugin…')).right, lessThanOrEqualTo(880 - 32));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the tab-order hint goes by the device, not the width: a narrow Mac window still says drag', (tester) async {
    addTearDown(() => isDesktop = false);
    for (final mac in [false, true]) {
      isDesktop = mac;
      pluginStore.clear();
      await open(tester); // 500 wide: the plugin's own page
      await tester.tap(find.text('Alpha').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('long-press it'), mac ? findsNothing : findsOneWidget);
      expect(find.textContaining('To change the order, drag'), mac ? findsOneWidget : findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a wide window: git install is a button in the header, beside the host switcher', (tester) async {
    final store = await open(tester);
    store.all[1].enabled = true;
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    await tester.pumpWidget(MaterialApp(home: phone(store, const PluginsScreen(key: ValueKey(2)), width: 1200, height: 900)));
    await tester.pump(const Duration(milliseconds: 100));
    final button = tester.getRect(find.text('Install from git URL…'));
    final switcher = tester.getRect(find.text(store.all[1].name));
    final title = tester.getRect(find.text('Plugins'));
    expect(switcher.left, greaterThan(title.right));
    expect(button.left, greaterThan(switcher.right));
    expect((switcher.center.dy - title.center.dy).abs(), lessThan(8), reason: 'on the title row');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('git URL: a bad URL is refused on the spot; a good one is cloned aside and shows what it would run before anything is installed',
      (tester) async {
    await open(tester, answer: (c) => c.contains('git clone') ? 'pocketrig-cloned' : c.contains('head -c 65536') ? _manifest('gamma', 'Gamma') : 'pocketrig-moved');
    await tester.tap(find.byTooltip('Install from git URL'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '--upload-pack=x');
    await tester.tap(find.text('Clone and review'));
    await tester.pumpAndSettle();
    expect(find.text('That is not a git URL.'), findsOneWidget, reason: 'the sheet asks again, with the reason');
    expect(ran.where((c) => c.contains('git clone')), isEmpty);

    await tester.enterText(find.byType(TextField), 'https://github.com/you/gamma.git');
    await tester.tap(find.text('Clone and review'));
    await tester.pumpAndSettle();
    expect(find.text('Install Gamma?'), findsOneWidget);
    expect(find.textContaining('run-gamma --secret-flag'), findsOneWidget, reason: 'the command it would run');
    expect(find.textContaining('team · markdown'), findsOneWidget);
    expect(ran.where((c) => c.contains('mv --')), isEmpty, reason: 'nothing is installed before the person agrees');

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(ran.last, contains('rm -rf'), reason: 'the clone is deleted');
    expect(ran.where((c) => c.contains('mv --')), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('git URL: Install moves the clone into place', (tester) async {
    await open(tester, answer: (c) => c.contains('git clone') ? 'pocketrig-cloned' : c.contains('head -c 65536') ? _manifest('gamma', 'Gamma') : 'pocketrig-moved');
    await tester.tap(find.byTooltip('Install from git URL'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'https://github.com/you/gamma.git');
    await tester.tap(find.text('Clone and review'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Install'));
    await tester.pumpAndSettle();
    expect(ran.any((c) => c.contains('mv --') && c.contains('/plugins/gamma')), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a plugin\'s page shows its commands; Delete asks first, then deletes the folder', (tester) async {
    await open(tester);
    await tester.tap(find.text('Beta').first);
    await tester.pumpAndSettle();
    expect(find.text('v2 · added by hand · on homelab'), findsOneWidget);
    expect(find.text('Where it shows'), findsOneWidget);
    expect(find.text('Team'), findsOneWidget);
    expect(find.text('Opening the tab'), findsOneWidget);
    expect(find.textContaining('run-beta --secret-flag'), findsOneWidget);
    expect(find.text('Check for update…'), findsNothing, reason: 'a dropped folder has no source to update from');
    await tester.tap(find.text('Delete plugin…'));
    await tester.pumpAndSettle();
    expect(find.text('Delete Beta?'), findsOneWidget);
    expect(find.textContaining('files on'), findsOneWidget, reason: 'says its files on the host are deleted');
    expect(ran.where((c) => c.startsWith('rm -rf')), isEmpty, reason: 'asked first');
    await tester.tap(find.widgetWithText(FilledButton, 'Delete plugin'));
    await tester.pumpAndSettle();
    expect(ran.any((c) => c.startsWith('rm -rf') && c.contains('/plugins/beta ') && c.contains('secrets/beta')), isTrue);
    expect(find.text('Delete plugin…'), findsNothing, reason: 'back on the list');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('updating a git plugin fetches, shows what it would run and change, and merges only after Update; Cancel leaves it', (tester) async {
    listing = '@@/p/alpha\n##git\n${_manifest('alpha', 'Alpha')}\n';
    final old = 'a' * 40, fresh = 'b' * 40;
    await open(tester, answer: (c) {
      if (c.contains('git fetch')) return 'pocketrig-fetched';
      if (c.contains('rev-parse')) return '$old\n$fresh\n';
      if (c.contains('git show')) return _manifest('alpha', 'Alpha').replaceAll('run-alpha --secret-flag', 'run-alpha --new-flag');
      if (c.contains('diff --stat')) return ' evil.mjs | 40 +++++\n 1 file changed\n';
      return c.contains('git merge') ? 'pocketrig-merged' : '';
    });
    await tester.tap(find.text('Alpha').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check for update…'));
    await tester.pumpAndSettle();
    expect(find.text('Update Alpha?'), findsOneWidget);
    expect(find.textContaining('run-alpha --new-flag'), findsOneWidget, reason: 'the command it would run after the update');
    expect(find.textContaining('evil.mjs'), findsOneWidget, reason: 'the changed files');
    expect(ran.where((c) => c.contains('git merge') || c.contains('git pull')), isEmpty, reason: 'nothing applied before the person agrees');

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(ran.where((c) => c.contains('git merge') || c.contains('git pull')), isEmpty, reason: 'declined: HEAD stays');

    await tester.tap(find.text('Check for update…')); // still on the plugin's page
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Update'));
    await tester.pumpAndSettle();
    expect(ran.where((c) => c.contains('git merge --ff-only $fresh')), hasLength(1), reason: 'the commit that was shown');
    expect(ran.where((c) => c.contains('git pull')), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

void secretTests() {
  testWidgets('a plugin with a secret: the field saves over stdin, never shows the value back, and Clear removes it', (tester) async {
    final store = await installFakes();
    final cmds = <String>[];
    final inputs = <String>[];
    var saved = false;
    final listing = '@@/p/sec\n${jsonEncode({
          'id': 'sec',
          'name': 'Sec',
          'secret': {'label': 'Sec token', 'help': 'Read-only token'},
          'tabs': [
            {'id': 't', 'title': 'T', 'on': ['rig'], 'render': 'markdown', 'run': 'x'},
          ],
        })}\n';
    SshExec.debugConnect = (h) async {
      late SshExec ssh;
      ssh = SshExec.fake((c) async {
        cmds.add(c);
        if (ssh.fakeInput != null) inputs.add(ssh.fakeInput!);
        if (c.contains('@@')) return listing;
        if (c.contains('pocketrig-saved')) {
          saved = true;
          return 'pocketrig-saved';
        }
        if (c.contains('rm -f')) saved = false;
        if (c.contains('pocketrig-yes')) return saved ? 'pocketrig-yes' : '';
        return '';
      });
      return ssh;
    };
    addTearDown(() => SshExec.debugConnect = null);
    for (final h in store.all.skip(1)) {
      h.enabled = false;
      addTearDown(() => h.enabled = true);
    }
    pluginStore.clear();
    await tester.binding.setSurfaceSize(const Size(500, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: phone(store, const PluginsScreen())));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Needs token'), findsOneWidget);
    await tester.tap(find.text('Sec').first);
    await tester.pumpAndSettle();
    expect(find.text('Sec token'), findsOneWidget);
    expect(find.text('Read-only token'), findsOneWidget);
    expect(find.text('Not set'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'tok-123-SECRET');
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField)).obscureText, isTrue);
    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(cmds.where((c) => c.contains('SECRET')), isEmpty, reason: 'the value is never in a command');
    expect(inputs, ['tok-123-SECRET']);
    expect(cmds.any((c) => c.contains('umask 077') && c.contains('.config/pocketrig/secrets/sec') && c.contains('mv ')), isTrue);
    expect(find.text('Saved'), findsOneWidget);
    expect(find.textContaining('SECRET'), findsNothing, reason: 'the value is not shown back');
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);

    await tester.tap(find.text('Clear'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Not set'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
