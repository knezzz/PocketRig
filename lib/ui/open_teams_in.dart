import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// What a running team opens on, from Settings › App: its details (the default) or its tiles. Kept in a small file next to the app's other
/// data, like [openAgentsOn]. A team that is stopped has no tiles and opens on its details. The Details | Tiles switch still works.
enum TeamView { details, tiles }

final openTeamsIn = ValueNotifier<TeamView>(TeamView.details);

const _file = 'open-teams-in';

/// Where the choice is saved. Tests point it at a temp file.
Future<File?> Function() openTeamsInFile = _path;

Future<File?> _path() async {
  try {
    return File('${(await getApplicationSupportDirectory()).path}/$_file');
  } catch (_) {
    return null; // tests and platforms without a support folder: keep the default
  }
}

/// Reads the saved choice, if any.
Future<void> loadOpenTeamsIn() async {
  try {
    final f = await openTeamsInFile();
    if (f == null || !await f.exists()) return;
    openTeamsIn.value = (await f.readAsString()).trim() == 'tiles' ? TeamView.tiles : TeamView.details;
  } catch (_) {}
}

Future<void> setOpenTeamsIn(TeamView v) async {
  openTeamsIn.value = v;
  try {
    await (await openTeamsInFile())?.writeAsString(v.name);
  } catch (_) {}
}

String openTeamsInLabel(TeamView v) => v == TeamView.tiles ? 'Tiles' : 'Details';
