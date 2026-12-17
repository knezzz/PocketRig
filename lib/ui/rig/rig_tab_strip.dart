import 'package:flutter/material.dart';

import '../../data/plugins.dart';
import '../../main.dart' show AppScope;
import '../../models.dart';
import '../tab_strip.dart';
import '../theme.dart';
import '../plugin_tab.dart' show pluginReorder, pluginTabId;

/// The rig page's tabs; Graph only while the rig runs.
enum RigTab {
  agents('Agents'),
  graph('Graph'),
  work('Work'),
  code('Code'),
  progress('Progress');

  const RigTab(this.label);
  final String label;
}


/// The rig page's tab row: Agents, Graph (a running rig), Work, Code, Progress, then the host's plugin tabs. The page and the Tiles
/// view both show it, so it is built once. [selected] is a [RigTab] name or a plugin tab id; one that is in no tab ('') shows none
/// selected (the Tiles view). [open]: the open tasks, shown on Work.
TabStrip<String> rigTabStrip(BuildContext context,
    {required Rig rig, required int open, required String selected, required ValueChanged<String> onChanged}) {
  final host = AppScope.of(context).active;
  final stopped = rig.status == 'stopped';
  final tabs = [RigTab.agents, if (!stopped) RigTab.graph, RigTab.work, RigTab.code, RigTab.progress];
  // The host's plugin tabs for a rig follow the built-in ones.
  final plugins = host == null ? const <PluginTabRef>[] : pluginStore.tabsFor(host, PluginScreen.rig);
  return TabStrip<String>(
    values: [for (final t in tabs) t.name, for (final p in plugins) pluginTabId(p)],
    labels: [for (final t in tabs) t == RigTab.work && open > 0 ? 'Work $open' : t.label, for (final p in plugins) p.title],
    selected: selected,
    onChanged: onChanged,
    semanticLabel: 'Team views',
    reorder: pluginReorder(context, host, PluginScreen.rig, plugins),
    flush: true,
    hairline: false,
  );
}

/// The Mac's row of tabs under the rig's bar: the same frame in Details and in Tiles, so neither the bar nor the row moves between them.
Widget rigTabRowFrame(BuildContext context, Widget strip) {
  final k = Tokens.of(context);
  return Container(
    decoration: BoxDecoration(color: k.ground, border: Border(bottom: BorderSide(color: k.border))),
    padding: const EdgeInsets.symmetric(horizontal: 20),
    child: strip,
  );
}
