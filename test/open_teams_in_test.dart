import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/ui/open_teams_in.dart';
import 'package:pocket_rig/ui/rig_screen.dart';
import 'package:pocket_rig/ui/theme.dart' show animateStatusSpinners;
import 'package:pocket_rig/ui/tiles_screen.dart' show TilesScreen;

import 'golden/fixtures.dart';

void main() {
  setUp(() => animateStatusSpinners = false);
  tearDown(() => openTeamsIn.value = TeamView.details);

  Future<void> openTeam(WidgetTester tester, String rigId) async {
    final store = await installFakes();
    await tester.pumpWidget(MaterialApp(home: phone(store, RigScreen(key: UniqueKey(), rig: rigFromFixture(rigId), projectName: 'app'))));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('Open teams in: Details (the default) opens the team on its agents, Tiles opens a running team on its tiles', (tester) async {
    await openTeam(tester, 'r-conveyor');
    expect(find.byType(TilesScreen), findsNothing, reason: 'the default is Details');
    openTeamsIn.value = TeamView.tiles;
    await openTeam(tester, 'r-conveyor');
    expect(find.byType(TilesScreen), findsOneWidget, reason: 'set to Tiles');
    openTeamsIn.value = TeamView.details;
    await openTeam(tester, 'r-conveyor');
    expect(find.byType(TilesScreen), findsNothing, reason: 'back to Details');
  });

  testWidgets('a stopped team has no tiles: it opens on its details even when Tiles is chosen', (tester) async {
    openTeamsIn.value = TeamView.tiles;
    await openTeam(tester, 'r-research');
    expect(find.byType(TilesScreen), findsNothing);
  });

  test('the choice is kept in a file and read back (after a restart); anything else reads as Details', () async {
    final dir = Directory.systemTemp.createTempSync('open-teams');
    addTearDown(() {
      openTeamsInFile = () async => null;
      dir.deleteSync(recursive: true);
    });
    final f = File('${dir.path}/open-teams-in');
    openTeamsInFile = () async => f;
    await setOpenTeamsIn(TeamView.tiles);
    expect(f.readAsStringSync(), 'tiles');
    openTeamsIn.value = TeamView.details;
    await loadOpenTeamsIn();
    expect(openTeamsIn.value, TeamView.tiles);
    f.writeAsStringSync('garbage');
    await loadOpenTeamsIn();
    expect(openTeamsIn.value, TeamView.details);
  });
}
