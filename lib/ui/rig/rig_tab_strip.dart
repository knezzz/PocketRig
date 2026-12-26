import 'package:flutter/material.dart';

import '../../data/host_store.dart' show isDesktop;
import '../../data/plugins.dart';
import '../../main.dart' show AppScope;
import '../../models.dart';
import '../tab_strip.dart';
import '../plugin_tab.dart' show pluginReorder, pluginTabId;

/// The team's tabs, in the canvas's order. Graph and Tiles only while the team runs.
enum RigTab {
  agents('Agents'),
  graph('Graph'),
  tiles('Tiles'),
  output('Output'),
  work('Work'),
  details('Details');

  const RigTab(this.label);
  final String label;
}

/// The tabs a team shows: Graph and Tiles are of a running team.
List<RigTab> rigTabs(Rig rig) => [for (final t in RigTab.values) if (rig.status != 'stopped' || (t != RigTab.graph && t != RigTab.tiles)) t];

/// The team's tab row: Agents, Graph, Tiles, Output, Work, Details, then the host's plugin tabs. [selected] is a [RigTab] name or a
/// plugin tab id. [open]: the open tasks, shown on Work; [agents]: the agents, shown on Agents (a window only).
TabStrip<String> rigTabStrip(BuildContext context,
    {required Rig rig, required int open, int agents = 0, required String selected, required ValueChanged<String> onChanged}) {
  final host = AppScope.of(context).active;
  final tabs = rigTabs(rig);
  final narrow = !isDesktop && MediaQuery.sizeOf(context).width < 360;
  // The host's plugin tabs for a rig follow the built-in ones.
  final plugins = host == null ? const <PluginTabRef>[] : pluginStore.tabsFor(host, PluginScreen.rig);
  return TabStrip<String>(
    values: [for (final t in tabs) t.name, for (final p in plugins) pluginTabId(p)],
    // The counts are for a window: a phone's tabs share the row without them.
    labels: [
      for (final t in tabs)
        if (!isDesktop) t.label else if (t == RigTab.work && open > 0) 'Work $open' else if (t == RigTab.agents && agents > 0) 'Agents $agents' else t.label,
      for (final p in plugins) p.title,
    ],
    selected: selected,
    onChanged: onChanged,
    semanticLabel: 'Team views',
    reorder: pluginReorder(context, host, PluginScreen.rig, plugins),
    flush: true,
    // Six tabs share a phone's 350: 8 each side fits them whole (the canvas), a window keeps the 14.
    tabPadding: isDesktop ? 14 : (narrow ? 3 : 8),
    labelSize: narrow ? 13 : null,
    hairline: false,
  );
}
