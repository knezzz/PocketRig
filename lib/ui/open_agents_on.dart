import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'agent_view_switch.dart';

/// Which screen an agent with a tmux session opens on, from Settings › App: its terminal (the default) or its chat.
/// Kept in a small file next to the app's other data. A subagent log, a just-started session and one without a
/// session always open the chat.
final openAgentsOn = ValueNotifier<AgentView>(AgentView.terminal);

const _file = 'open-agents-on';

/// Where the choice is saved. Tests point it at a temp file.
Future<File?> Function() openAgentsOnFile = _path;

Future<File?> _path() async {
  try {
    return File('${(await getApplicationSupportDirectory()).path}/$_file');
  } catch (_) {
    return null; // tests and platforms without a support folder: keep the default
  }
}

/// Reads the saved choice, if any.
Future<void> loadOpenAgentsOn() async {
  try {
    final f = await openAgentsOnFile();
    if (f == null || !await f.exists()) return;
    openAgentsOn.value = (await f.readAsString()).trim() == 'chat' ? AgentView.chat : AgentView.terminal;
  } catch (_) {}
}

Future<void> setOpenAgentsOn(AgentView v) async {
  openAgentsOn.value = v;
  try {
    await (await openAgentsOnFile())?.writeAsString(v.name);
  } catch (_) {}
}

/// What a click on a running rig in the Mac sidebar opens, from Settings › App: its tiles (the default) or its details.
/// What a team opens on from the sidebar: its Tiles, or its Agents list (the setting's two values).
enum RigMode { tiles, rig }

final sidebarRigOpens = ValueNotifier<RigMode>(RigMode.tiles);

const _rigFile = 'sidebar-rig-opens';

Future<void> loadSidebarRigOpens() async {
  try {
    final f = await openAgentsOnFile(); // same folder; tests point it at a temp file
    final g = f == null ? null : File('${f.parent.path}/$_rigFile');
    if (g == null || !await g.exists()) return;
    sidebarRigOpens.value = (await g.readAsString()).trim() == 'rig' ? RigMode.rig : RigMode.tiles;
  } catch (_) {}
}

Future<void> setSidebarRigOpens(RigMode m) async {
  sidebarRigOpens.value = m;
  try {
    final f = await openAgentsOnFile();
    if (f != null) await File('${f.parent.path}/$_rigFile').writeAsString(m.name);
  } catch (_) {}
}

String sidebarRigOpensLabel(RigMode m) => m == RigMode.rig ? 'Details' : 'Tiles';

String openAgentsOnLabel(AgentView v) => v == AgentView.chat ? 'Chat' : 'Terminal';

/// What clicking an agent in the graph shows in its floating panel, from Settings › App: its chat (the default) or its terminal.
final graphPeekView = ValueNotifier<AgentView>(AgentView.chat);

const _peekFile = 'graph-peek';

Future<void> loadGraphPeek() async {
  try {
    final f = await openAgentsOnFile(); // same folder; tests point it at a temp file
    final g = f == null ? null : File('${f.parent.path}/$_peekFile');
    if (g == null || !await g.exists()) return;
    graphPeekView.value = (await g.readAsString()).trim() == 'terminal' ? AgentView.terminal : AgentView.chat;
  } catch (_) {}
}

Future<void> setGraphPeek(AgentView v) async {
  graphPeekView.value = v;
  try {
    final f = await openAgentsOnFile();
    if (f != null) await File('${f.parent.path}/$_peekFile').writeAsString(v.name);
  } catch (_) {}
}
