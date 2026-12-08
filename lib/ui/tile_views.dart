import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'agent_view_switch.dart';

/// Which view each Claude agent's tile shows in the Mac's grid (terminal or chat), by `hostId|rig|seat`. The choice sticks per agent;
/// an agent with no entry shows its terminal. Kept in a small file next to the app's other data, like [openAgentsOn].
final tileViews = ValueNotifier<Map<String, AgentView>>(const {});

const _file = 'tile-views';

/// Where the choices are saved. Tests point it at a temp file or null.
Future<File?> Function() tileViewsFile = _path;

Future<File?> _path() async {
  try {
    return File('${(await getApplicationSupportDirectory()).path}/$_file');
  } catch (_) {
    return null;
  }
}

AgentView tileViewOf(String hostId, String rig, String seat) => tileViews.value['$hostId|$rig|$seat'] ?? AgentView.terminal;

Future<void> loadTileViews() async {
  try {
    final f = await tileViewsFile();
    if (f == null || !await f.exists()) return;
    final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
    tileViews.value = {for (final e in j.entries) e.key: e.value == 'chat' ? AgentView.chat : AgentView.terminal};
  } catch (_) {}
}

/// Writes one after another, so two quick switches cannot land out of order.
Future<void> _saving = Future.value();

Future<void> setTileView(String hostId, String rig, String seat, AgentView v) {
  tileViews.value = {...tileViews.value, '$hostId|$rig|$seat': v};
  return _saving = _saving.then((_) async {
    try {
      await (await tileViewsFile())?.writeAsString(jsonEncode({for (final e in tileViews.value.entries) e.key: e.value.name}));
    } catch (_) {}
  });
}
